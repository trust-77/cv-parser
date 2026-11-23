"""SQL of the API, in one place (ADR-029: plain SQL with psycopg 3, no ORM).

Rules:
  - every SQL fragment is a constant; user input only travels as parameters (%(name)s);
  - cv_documents and extraction_runs are read with EXPLICIT columns: cv_api cannot read raw_text
    nor raw_llm_output, so "SELECT *" on them is refused by the database (column grants, ADR-015);
  - computed indicators (age, years of experience) come from the views, never recomputed here (ADR-011).
"""
import datetime as dt
from dataclasses import dataclass, field
from typing import Any

from psycopg import Connection, sql


def partial_date(value: dt.date | None, precision: str | None) -> str | None:
    """date + precision (ADR-008) → '2019' | '2020-03' | '2020-03-15'."""
    if value is None:
        return None
    if precision == "year":
        return f"{value.year:04d}"
    if precision == "month":
        return f"{value.year:04d}-{value.month:02d}"
    return value.isoformat()


def normalize_skill(name: str) -> str:
    """Same rule as normalize_skill_name() in SQL (not granted to cv_api): trimmed, single spaces, lowercase."""
    return " ".join(name.split()).lower()


def like_pattern(text: str) -> str:
    """'50%_x' → '%50\\%\\_x%': the user's % and _ are literal characters, not wildcards."""
    escaped = text.replace("\\", "\\\\").replace("%", "\\%").replace("_", "\\_")
    return f"%{escaped}%"


# ------------------------------------------------------------------------------------------------
# List of candidates
# ------------------------------------------------------------------------------------------------
SORTS = {
    "received_desc": "d.received_at DESC, c.id DESC",
    "received_asc": "d.received_at ASC, c.id ASC",
    "name": "lower(c.last_name) ASC NULLS LAST, lower(c.first_name) ASC NULLS LAST, c.id ASC",
    "experience_desc": "c.years_of_experience DESC NULLS LAST, c.id ASC",
}


@dataclass
class CandidateFilters:
    q: str | None = None
    profile_categories: list[str] = field(default_factory=list)
    skills: list[str] = field(default_factory=list)
    language: str | None = None
    min_level: str | None = None
    min_years: float | None = None
    statuses: list[str] = field(default_factory=list)

    def where(self) -> tuple[sql.Composable, dict[str, Any]]:
        conds: list[str] = []
        params: dict[str, Any] = {}
        if self.q:
            conds.append("concat_ws(' ', c.first_name, c.last_name, c.headline) ILIKE %(q)s")
            params["q"] = like_pattern(self.q)
        if self.profile_categories:
            conds.append("c.profile_category = ANY(%(profiles)s)")
            params["profiles"] = self.profile_categories
        if self.skills:
            # ALL requested skills: no requested skill may be missing. A name is resolved like at
            # ingestion: alias first ('js' → javascript), then the normalized name.
            conds.append("""NOT EXISTS (
                SELECT 1 FROM unnest(%(skills)s::text[]) AS w(name)
                WHERE NOT EXISTS (
                    SELECT 1 FROM candidate_skills cs
                    WHERE cs.candidate_id = c.id
                      AND cs.skill_id = coalesce(
                            (SELECT a.skill_id FROM skill_aliases a WHERE a.alias = w.name),
                            (SELECT s.id FROM skills s WHERE s.normalized_name = w.name))))""")
            params["skills"] = [normalize_skill(s) for s in self.skills]
        if self.language:
            conds.append("""EXISTS (
                SELECT 1 FROM candidate_languages l
                LEFT JOIN ref_language_level r ON r.code = l.level
                WHERE l.candidate_id = c.id AND l.language_code = %(language)s
                  AND (%(min_level)s::text IS NULL
                       OR r.rank >= (SELECT m.rank FROM ref_language_level m WHERE m.code = %(min_level)s)))""")
            params["language"] = self.language
            params["min_level"] = self.min_level
        if self.min_years is not None:
            conds.append("c.years_of_experience >= %(min_years)s")
            params["min_years"] = self.min_years
        if self.statuses:
            conds.append("c.document_status = ANY(%(statuses)s)")
            params["statuses"] = self.statuses
        if not conds:
            return sql.SQL(""), params
        return sql.SQL("WHERE ") + sql.SQL(" AND ").join(sql.SQL(c) for c in conds), params


LIST_FROM = sql.SQL("FROM v_candidates c JOIN cv_documents d ON d.id = c.document_id ")


def list_candidates(conn: Connection, filters: CandidateFilters, sort: str, page: int, page_size: int):
    where, params = filters.where()
    # same transaction (repeatable read): the total and the page come from the same snapshot
    total = conn.execute(sql.SQL("SELECT count(*) AS n ") + LIST_FROM + where, params).fetchone()["n"]
    rows = conn.execute(
        sql.SQL("""SELECT c.id, c.first_name, c.last_name, c.headline, c.city, c.country_code,
                          c.profile_category, c.years_of_experience, c.years_of_experience_incl_internships,
                          c.age, c.document_status AS status, d.received_at """)
        + LIST_FROM + where
        + sql.SQL(" ORDER BY " + SORTS[sort] + " LIMIT %(limit)s OFFSET %(offset)s"),
        params | {"limit": page_size, "offset": (page - 1) * page_size}).fetchall()
    return total, rows


# ------------------------------------------------------------------------------------------------
# Detail of a candidate
# ------------------------------------------------------------------------------------------------
def _location(row: dict) -> dict:
    return {"city": row["city"], "country": row["country"], "country_code": row["country_code"]}


def get_candidate(conn: Connection, candidate_id: int) -> dict | None:
    c = conn.execute("""
        SELECT c.*, d.status_reason, d.received_at, d.reviewed_at,
               r.llm_model, r.prompt_version, r.schema_version, r.finished_at, r.replay_of_run_id
        FROM v_candidates c
        JOIN cv_documents d    ON d.id = c.document_id
        JOIN extraction_runs r ON r.id = c.extraction_run_id
        WHERE c.id = %(id)s""", {"id": candidate_id}).fetchone()
    if c is None:
        return None
    p = {"id": candidate_id}
    educations = conn.execute("""
        SELECT degree, field_of_study, institution, city, country, country_code, period_raw,
               start_date, start_date_precision, end_date, end_date_precision, is_current
        FROM educations WHERE candidate_id = %(id)s ORDER BY sort_order""", p).fetchall()
    experiences = conn.execute("""
        SELECT job_title, company, employment_type, employment_type_raw, city, country, country_code,
               period_raw, start_date, start_date_precision, end_date, end_date_precision, is_current,
               description, technologies
        FROM experiences WHERE candidate_id = %(id)s ORDER BY sort_order""", p).fetchall()
    skills = conn.execute("""
        SELECT s.normalized_name AS name, cs.raw_name, s.category, s.is_curated
        FROM candidate_skills cs JOIN skills s ON s.id = cs.skill_id
        WHERE cs.candidate_id = %(id)s ORDER BY cs.sort_order""", p).fetchall()
    languages = conn.execute("""
        SELECT name_raw AS name, language_code, level_raw, level
        FROM candidate_languages WHERE candidate_id = %(id)s ORDER BY sort_order""", p).fetchall()
    certifications = conn.execute("""
        SELECT name, issuer, issued_date, issued_date_precision
        FROM certifications WHERE candidate_id = %(id)s ORDER BY sort_order""", p).fetchall()
    projects = conn.execute("""
        SELECT name, description, technologies, url
        FROM projects WHERE candidate_id = %(id)s ORDER BY sort_order""", p).fetchall()

    def dated(row: dict, *names: str) -> dict:
        out = {k: v for k, v in row.items() if not k.endswith(("_date", "_precision"))}
        for n in names:
            out[n] = partial_date(row[n], row[f"{n}_precision"])
        return out

    return {
        "id": c["id"], "first_name": c["first_name"], "last_name": c["last_name"], "headline": c["headline"],
        "birth_date": partial_date(c["birth_date"], c["birth_date_precision"]), "age": c["age"],
        "location": _location(c),
        "contact": {k: c[k] for k in ("email", "phone", "linkedin_url", "github_url", "website_url")},
        "summary": c["summary"], "profile_category": c["profile_category"],
        "years_of_experience": c["years_of_experience"],
        "years_of_experience_incl_internships": c["years_of_experience_incl_internships"],
        "interests": c["interests"],
        "educations": [dated(e, "start_date", "end_date") | {"location": _location(e)} for e in educations],
        "experiences": [dated(e, "start_date", "end_date") | {"location": _location(e)} for e in experiences],
        "skills": skills,
        "languages": languages,
        "certifications": [dated(x, "issued_date") for x in certifications],
        "projects": projects,
        "document": {"id": c["document_id"], "file_name": c["file_name"], "status": c["document_status"],
                     # the reasons of a needs_review document, or what was checked when a human approved it
                     "review_reasons": (c["status_reason"] or "").splitlines()
                     if c["document_status"] == "needs_review" or c["reviewed_at"] else [],
                     "received_at": c["received_at"], "reviewed_at": c["reviewed_at"]},
        "extraction": {"run_id": c["extraction_run_id"], "llm_model": c["llm_model"],
                       "prompt_version": c["prompt_version"], "schema_version": c["schema_version"],
                       "finished_at": c["finished_at"], "is_replay": c["replay_of_run_id"] is not None},
    }


# ------------------------------------------------------------------------------------------------
# Statistics (dashboard overview)
# ------------------------------------------------------------------------------------------------
DOCUMENT_STATUSES = ["received", "processing", "done", "needs_review", "failed", "purged"]


def stats_overview(conn: Connection, top_skills: int) -> dict:
    by_status = conn.execute("""
        SELECT s.key, count(d.id) AS count
        FROM unnest(%(statuses)s::text[]) WITH ORDINALITY AS s(key, ord)
        LEFT JOIN cv_documents d ON d.status = s.key
        GROUP BY s.key, s.ord ORDER BY s.ord""", {"statuses": DOCUMENT_STATUSES}).fetchall()
    total = conn.execute("SELECT count(*) AS n FROM candidates").fetchone()["n"]
    profiles = conn.execute("""
        SELECT key, label, count FROM (
            SELECT r.code AS key, r.label_fr AS label, count(c.id) AS count, r.sort_order AS ord
            FROM ref_profile_category r LEFT JOIN candidates c ON c.profile_category = r.code
            GROUP BY r.code, r.label_fr, r.sort_order
            UNION ALL
            SELECT NULL, NULL, count(*), 32767 FROM candidates WHERE profile_category IS NULL
        ) x ORDER BY ord""").fetchall()
    skills = conn.execute("""
        SELECT s.normalized_name AS name, s.category, count(*) AS count
        FROM candidate_skills cs JOIN skills s ON s.id = cs.skill_id
        GROUP BY s.id ORDER BY count DESC, name LIMIT %(n)s""", {"n": top_skills}).fetchall()
    lang_rows = conn.execute("""
        SELECT l.language_code, l.level, r.rank, count(*) AS count
        FROM candidate_languages l LEFT JOIN ref_language_level r ON r.code = l.level
        WHERE l.language_code IS NOT NULL
        GROUP BY l.language_code, l.level, r.rank""").fetchall()
    languages: dict[str, dict] = {}
    for r in sorted(lang_rows, key=lambda r: (r["rank"] is None, r["rank"] or 0)):
        lang = languages.setdefault(r["language_code"],
                                    {"language_code": r["language_code"], "candidates": 0, "levels": []})
        lang["candidates"] += r["count"]          # UNIQUE (candidate, language): one row per candidate
        lang["levels"].append({"key": r["level"], "count": r["count"]})
    # brackets: [lo, hi) ; the "unknown" row (key NULL) comes last
    ages = conn.execute("""
        WITH b(key, lo, hi, ord) AS (VALUES ('<25', NULL::int, 25, 1), ('25-34', 25, 35, 2),
                                            ('35-44', 35, 45, 3), ('45-54', 45, 55, 4), ('55+', 55, NULL, 5))
        SELECT key, count FROM (
            SELECT b.key, count(c.id) AS count, b.ord FROM b
            LEFT JOIN v_candidates c ON c.age >= coalesce(b.lo, 0) AND c.age < coalesce(b.hi, 1000)
            GROUP BY b.key, b.ord
            UNION ALL SELECT NULL, count(*), 99 FROM v_candidates WHERE age IS NULL
        ) x ORDER BY ord""").fetchall()
    experience = conn.execute("""
        WITH b(key, lo, hi, ord) AS (VALUES ('<2', 0::numeric, 2::numeric, 1), ('2-5', 2, 5, 2),
                                            ('5-10', 5, 10, 3), ('10+', 10, NULL, 4))
        SELECT key, count FROM (
            SELECT b.key, count(c.id) AS count, b.ord FROM b
            LEFT JOIN v_candidates c ON c.years_of_experience >= b.lo
                                    AND c.years_of_experience < coalesce(b.hi, 1000)
            GROUP BY b.key, b.ord
            UNION ALL SELECT NULL, count(*), 99 FROM v_candidates WHERE years_of_experience IS NULL
        ) x ORDER BY ord""").fetchall()
    unknown_age = next(a["count"] for a in ages if a["key"] is None)
    return {
        "documents_by_status": by_status, "candidates_total": total, "profiles": profiles,
        "top_skills": skills,
        "languages": sorted(languages.values(), key=lambda x: (-x["candidates"], x["language_code"])),
        "age_brackets": ages, "unknown_age_share": round(unknown_age / total, 3) if total else 0.0,
        "experience_brackets": experience,
    }


# ------------------------------------------------------------------------------------------------
# Documents to handle and the two actions (ADR-038)
# ------------------------------------------------------------------------------------------------
def list_documents(conn: Connection, statuses: list[str], page: int, page_size: int):
    params = {"statuses": statuses, "limit": page_size, "offset": (page - 1) * page_size}
    total = conn.execute("SELECT count(*) AS n FROM cv_documents WHERE status = ANY(%(statuses)s)", params).fetchone()["n"]
    rows = conn.execute("""
        SELECT d.id, d.file_name, d.status, d.status_reason, d.received_at,
               c.id AS candidate_id, nullif(concat_ws(' ', c.first_name, c.last_name), '') AS candidate_name
        FROM cv_documents d LEFT JOIN candidates c ON c.document_id = d.id
        WHERE d.status = ANY(%(statuses)s)
        ORDER BY d.received_at DESC, d.id DESC
        LIMIT %(limit)s OFFSET %(offset)s""", params).fetchall()
    items = [{k: v for k, v in r.items() if k != "status_reason"} | {"reasons": (r["status_reason"] or "").splitlines()}
             for r in rows]
    return total, items


def _write(conn: Connection) -> None:
    # API sessions are read-only by default (ADR-029): only these two actions open a read-write transaction,
    # and the cv_api role can still only run the two SECURITY DEFINER functions, not write a table.
    conn.execute("SET TRANSACTION READ WRITE")


def approve_document(conn: Connection, document_id: int) -> dict:
    _write(conn)
    return conn.execute("SELECT * FROM approve_document(%(id)s)", {"id": document_id}).fetchone()


def delete_document(conn: Connection, document_id: int) -> dict:
    _write(conn)
    return conn.execute("SELECT * FROM delete_document(%(id)s)", {"id": document_id}).fetchone()


# ------------------------------------------------------------------------------------------------
# Skills present in at least one CV (autocomplete of the dashboard filter)
# ------------------------------------------------------------------------------------------------
def list_skills(conn: Connection, q: str | None, limit: int) -> list[dict]:
    # a search also matches the aliases: "js" finds javascript
    return conn.execute("""
        SELECT s.normalized_name AS name, s.category, count(*) AS count
        FROM candidate_skills cs JOIN skills s ON s.id = cs.skill_id
        WHERE %(q)s::text IS NULL
           OR s.normalized_name ILIKE %(q)s
           OR EXISTS (SELECT 1 FROM skill_aliases a WHERE a.skill_id = s.id AND a.alias ILIKE %(q)s)
        GROUP BY s.id
        ORDER BY count DESC, name
        LIMIT %(limit)s""", {"q": like_pattern(normalize_skill(q)) if q else None, "limit": limit}).fetchall()


# ------------------------------------------------------------------------------------------------
# Taxonomies
# ------------------------------------------------------------------------------------------------
def taxonomies(conn: Connection) -> dict:
    def ref(table: str) -> list[dict]:
        return conn.execute(sql.SQL("SELECT code, label_fr AS label FROM {} ORDER BY sort_order, code")
                            .format(sql.Identifier(table))).fetchall()
    return {
        "profile_categories": ref("ref_profile_category"),
        "skill_categories": ref("ref_skill_category"),
        "employment_types": ref("ref_employment_type"),
        "language_levels": conn.execute(
            "SELECT code, label_fr AS label, rank FROM ref_language_level ORDER BY rank").fetchall(),
    }
