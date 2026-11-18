#!/usr/bin/env python3
"""Evaluates the LLM extraction against the ground truth (docs/ANNOTATION_GUIDE.md).

Compares, for every test CV that has an expected JSON, the RAW LLM output of its latest run
(extraction_runs.raw_llm_output) with tests/fixtures/expected/<cv>.json, and writes a report to
tests/reports/eval_<date>_<label>.md (+ .json with every output, so that history is never lost).

TEST ENVIRONMENT ONLY (ADR-035): every mode except --self-test needs CV_ENV=test.

Usage:
    CV_ENV=test scripts/evaluate.py     # evaluate what is already in the database (0 LLM call)
    scripts/evaluate.py --run           # reset the test CVs, drop them one by one, wait, evaluate
                                        #   (1 LLM call per CV; --interval keeps under the RPM quota)
    scripts/evaluate.py --replay        # re-ingest the stored LLM outputs with the CURRENT normalization
                                        #   (replay_extraction(), 0 LLM call), then evaluate
    scripts/evaluate.py --self-test     # checks the scoring itself (no database, no LLM)

Options: --interval SECONDS (default 5, i.e. <= 12 requests/min), --label TEXT, --no-report.

Besides the scores (computed on the RAW LLM output), the report gives:
  - the LLM token usage per CV, read from the n8n execution data (n8n_db) — ADR-026;
  - the hygiene of the NORMALIZED data in cv_db: stored values that still contain a line break.
"""
import argparse
import datetime as dt
import difflib
import hashlib
import json
import os
import re
import shutil
import subprocess
import sys
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
FIXTURES = ROOT / "tests" / "fixtures"
REPORTS = ROOT / "tests" / "reports"


def load_env() -> tuple[str, Path, dict]:
    """Same rule as scripts/lib/env.sh: CV_ENV=prod → .env, CV_ENV=test → .env.test."""
    env = os.environ.get("CV_ENV", "prod")
    path = ROOT / (".env" if env == "prod" else f".env.{env}")
    values = {}
    if path.exists():
        for line in path.read_text().splitlines():
            if "=" in line and not line.lstrip().startswith("#"):
                k, v = line.split("=", 1)
                values[k.strip()] = v.strip()
    return env, path, values


CV_ENV, ENV_FILE, ENV = load_env()
DATA = ROOT / ENV.get("DATA_DIR", "./data")
COMPOSE = ["docker", "compose", "--env-file", str(ENV_FILE)]
MAIN_SECTIONS = ["identity", "experiences", "educations", "skills", "languages"]
TARGET = 0.90

# ----------------------------------------------------------------------------------------------
# Normalization used for comparison (docs/ANNOTATION_GUIDE.md §3)
# ----------------------------------------------------------------------------------------------
DASHES = re.compile(r"[‐-―−]")      # ‐ - ‒ – — ― −  → -
QUOTES = re.compile(r"[‘’ʼ`´]")      # typographic apostrophes → '


def norm_text(v):
    if v is None:
        return None
    s = DASHES.sub("-", str(v))
    s = QUOTES.sub("'", s)
    return re.sub(r"\s+", " ", s).strip().casefold() or None


def norm_url(v):
    if v is None:
        return None
    s = re.sub(r"\s+", "", str(v)).casefold()
    s = re.sub(r"^https?://", "", s)
    s = re.sub(r"^www\.", "", s)
    return s.rstrip("/") or None


def norm_phone(v):
    return re.sub(r"[^\d+]", "", str(v)) or None if v is not None else None


def similar(a, b):
    a, b = norm_text(a) or "", norm_text(b) or ""
    if not a and not b:
        return 1.0
    return difflib.SequenceMatcher(None, a, b).ratio()


KIND = {"url": norm_url, "phone": norm_phone, "text": norm_text, "exact": lambda v: v}


def get(obj, path):
    for key in path.split("."):
        obj = obj.get(key) if isinstance(obj, dict) else None
    return obj


# fields compared exactly (after normalization), per section
FIELDS = {
    "identity": [("first_name", "text"), ("last_name", "text"), ("headline", "text"), ("birth_date", "exact"),
                 ("location.city", "text"), ("location.country", "text"), ("location.country_code", "exact"),
                 ("email", "text"), ("phone", "phone"), ("linkedin_url", "url"), ("github_url", "url"),
                 ("website_url", "url"), ("profile_category", "exact")],
    "educations": [("degree", "text"), ("field_of_study", "text"), ("institution", "text"),
                   ("location.city", "text"), ("location.country", "text"), ("location.country_code", "exact"),
                   ("period_raw", "text"), ("start_date", "exact"), ("end_date", "exact"), ("is_current", "exact")],
    "experiences": [("job_title", "text"), ("company", "text"), ("employment_type_raw", "text"),
                    ("employment_type", "exact"), ("location.city", "text"), ("location.country", "text"),
                    ("location.country_code", "exact"), ("period_raw", "text"), ("start_date", "exact"),
                    ("end_date", "exact"), ("is_current", "exact")],
    "languages": [("name", "text"), ("language_code", "exact"), ("level_raw", "text"), ("level", "exact")],
    "certifications": [("name", "text"), ("issuer", "text"), ("issued_date", "exact")],
    "projects": [("name", "text"), ("url", "url")],
}
# key fields used to pair list items by content (not by position)
MATCH_KEYS = {"educations": ["degree", "field_of_study", "institution", "period_raw"],
              "experiences": ["job_title", "company", "period_raw"],
              "languages": ["name", "language_code"], "certifications": ["name"], "projects": ["name"]}
FREE_TEXT = {"identity": ["summary"], "experiences": ["description"], "projects": ["description"]}
SETS = {"experiences": "technologies", "projects": "technologies"}


def pair(expected, got, keys):
    """Greedy best-first pairing of list items on the similarity of their key fields."""
    scores = sorted(((sum(similar(get(e, k), get(g, k)) for k in keys) / len(keys), i, j)
                     for i, e in enumerate(expected) for j, g in enumerate(got)), reverse=True)
    used_e, used_g, pairs = set(), set(), []
    for s, i, j in scores:
        if s >= 0.5 and i not in used_e and j not in used_g:
            pairs.append((i, j)); used_e.add(i); used_g.add(j)
    missing = [i for i in range(len(expected)) if i not in used_e]
    extra = [j for j in range(len(got)) if j not in used_g]
    return pairs, missing, extra


class Score:
    def __init__(self):
        self.fields = {}     # section → [correct, total, correct_informative, total_informative]
        self.sets = {}       # name → [tp, fp, fn]
        self.free = []       # similarities
        self.extra = {}      # section → number of extra items
        self.errors = []     # (section, path, expected, got)
        self.skill_categories = [0, 0]

    def field(self, section, path, kind, e, g, missing_item=False):
        # a missing list item counts ALL its fields wrong, including the expected nulls
        ok = not missing_item and KIND[kind](e) == KIND[kind](g)
        f = self.fields.setdefault(section, [0, 0, 0, 0])
        f[0] += ok; f[1] += 1
        if e is not None:
            f[2] += ok; f[3] += 1
        if not ok:
            self.errors.append((section, path, e, g))

    def set_(self, name, expected, got):
        e = [norm_text(x) for x in expected or []]
        g = [norm_text(x) for x in got or []]
        rest = list(g); tp = 0
        for x in e:
            if x in rest:
                rest.remove(x); tp += 1
        s = self.sets.setdefault(name, [0, 0, 0])
        s[0] += tp; s[1] += len(g) - tp; s[2] += len(e) - tp
        if len(e) - tp or len(g) - tp:
            missing = [x for x in e if x not in g]; extra = [x for x in g if x not in e]
            self.errors.append((name, "", missing or None, extra or None))


def f1(tp, fp, fn):
    p = tp / (tp + fp) if tp + fp else 1.0
    r = tp / (tp + fn) if tp + fn else 1.0
    return (2 * p * r / (p + r) if p + r else 0.0), p, r


def score_cv(expected, got):
    sc = Score()
    got = got or {}
    ec, gc = expected["candidate"], got.get("candidate") or {}
    for path, kind in FIELDS["identity"]:
        sc.field("identity", f"candidate.{path}", kind, get(ec, path), get(gc, path))
    for name in FREE_TEXT["identity"]:
        if ec.get(name) is not None or gc.get(name) is not None:
            sc.free.append(similar(ec.get(name), gc.get(name)))
    for section in ["educations", "experiences", "languages", "certifications", "projects"]:
        exp_items, got_items = expected[section], got.get(section) or []
        pairs, missing, extra = pair(exp_items, got_items, MATCH_KEYS[section])
        sc.extra[section] = sc.extra.get(section, 0) + len(extra)
        for i, j in pairs + [(i, None) for i in missing]:
            e = exp_items[i]; g = got_items[j] if j is not None else {}
            for path, kind in FIELDS[section]:
                sc.field(section, f"{section}[{i}].{path}", kind, get(e, path), get(g, path), missing_item=j is None)
            for name in FREE_TEXT.get(section, []):
                if e.get(name) is not None or g.get(name) is not None:
                    sc.free.append(similar(e.get(name), g.get(name)))
            if section in SETS:
                sc.set_(f"{section}.technologies", e.get("technologies"), g.get("technologies"))
        for j in extra:
            sc.errors.append((section, f"{section}[extra]", None, got_items[j]))
    # skills: multiset of names (duplicates count), then category of the matched ones
    sc.set_("skills", [s["name"] for s in expected["skills"]], [s.get("name") for s in got.get("skills") or []])
    got_cat = {}
    for s in got.get("skills") or []:
        got_cat.setdefault(norm_text(s.get("name")), s.get("category"))
    for s in expected["skills"]:
        key = norm_text(s["name"])
        if key in got_cat:
            sc.skill_categories[0] += got_cat[key] == s["category"]; sc.skill_categories[1] += 1
    sc.set_("interests", expected["interests"], got.get("interests"))
    return sc


def merge(scores):
    total = Score()
    for sc in scores:
        for k, v in sc.fields.items():
            t = total.fields.setdefault(k, [0, 0, 0, 0])
            for n in range(4):
                t[n] += v[n]
        for k, v in sc.sets.items():
            t = total.sets.setdefault(k, [0, 0, 0])
            for n in range(3):
                t[n] += v[n]
        for k, v in sc.extra.items():
            total.extra[k] = total.extra.get(k, 0) + v
        total.free += sc.free
        total.skill_categories[0] += sc.skill_categories[0]; total.skill_categories[1] += sc.skill_categories[1]
    return total


def section_scores(sc):
    out = {}
    for k, (c, t, ci, ti) in sc.fields.items():
        out[k] = {"score": c / t if t else 1.0, "correct": c, "total": t,
                  "informative": ci / ti if ti else 1.0, "extra_items": sc.extra.get(k, 0)}
    for k, (tp, fp, fn) in sc.sets.items():
        f, p, r = f1(tp, fp, fn)
        out[k] = {"score": f, "precision": p, "recall": r, "tp": tp, "fp": fp, "fn": fn}
    return out


# ----------------------------------------------------------------------------------------------
# Database / pipeline
# ----------------------------------------------------------------------------------------------
def sql(query, db="cv_db"):
    res = subprocess.run([*COMPOSE, "exec", "-T", "db", "sh", "-c",
                          f'psql -X -v ON_ERROR_STOP=1 -U "$POSTGRES_USER" -d {db} -tA -c "$1"', "sh", query],
                         cwd=ROOT, capture_output=True, text=True, check=True)
    return res.stdout.strip()


def fixtures():
    out = []
    for exp in sorted((FIXTURES / "expected").glob("*.json")):
        pdf = FIXTURES / "cvs" / f"{exp.stem}.pdf"
        if pdf.exists():
            out.append({"name": exp.stem, "pdf": pdf, "expected": json.loads(exp.read_text()),
                        "sha": hashlib.sha256(pdf.read_bytes()).hexdigest()})
    return out


def load_outputs(fx):
    shas = ",".join(f"'{f['sha']}'" for f in fx)
    rows = json.loads(sql(f"""
        SELECT coalesce(json_agg(x), '[]') FROM (
          SELECT d.file_sha256 AS sha, d.status, d.status_reason, r.prompt_version, r.llm_model,
                 r.status AS run_status, r.raw_llm_output AS output, r.replay_of_run_id IS NOT NULL AS replayed,
                 -- duration, start and execution of the LLM run (the run itself, or the one a replay re-used)
                 src.duration_ms, src.started_at, src.n8n_execution_id AS execution_id
          FROM cv_documents d
          LEFT JOIN LATERAL (SELECT * FROM extraction_runs r WHERE r.document_id = d.id
                             ORDER BY r.id DESC LIMIT 1) r ON true
          LEFT JOIN extraction_runs src ON src.id = coalesce(r.replay_of_run_id, r.id)
          WHERE d.file_sha256 IN ({shas})) x"""))
    return {r["sha"]: r for r in rows}


# Token usage is not reachable from the main flow of the n8n workflow (ADR-026): it is only in the
# run data of the Gemini sub-node, saved by n8n in n8n_db.execution_data (format "flatted").
# Decoded with the flatted library shipped in the n8n image. Best effort: executions are pruned after 7 days.
FLATTED_DECODER = r"""
const {parse} = require('/usr/local/lib/node_modules/n8n/node_modules/flatted');
let s = ''; process.stdin.on('data', d => s += d).on('end', () => {
  const rows = JSON.parse(s || '{}'), out = {};
  for (const [id, data] of Object.entries(rows)) {
    const u = {input_tokens: 0, output_tokens: 0, llm_ms: 0, calls: 0};
    for (const runs of Object.values(parse(data).resultData.runData))
      for (const r of runs) {
        const t = r.data && r.data.ai_languageModel && r.data.ai_languageModel[0][0].json.tokenUsage;
        if (t) { u.input_tokens += t.promptTokens || 0; u.output_tokens += t.completionTokens || 0;
                 u.llm_ms += r.executionTime || 0; u.calls += 1; }
      }
    out[id] = u;
  }
  console.log(JSON.stringify(out));
});"""


def token_usage(outputs):
    ids = sorted({o["execution_id"] for o in outputs.values() if (o.get("execution_id") or "").isdigit()})
    if not ids:
        return {}
    try:
        rows = sql(f"""SELECT coalesce(json_object_agg("executionId", data), '{{}}') FROM execution_data
                       WHERE "executionId" IN ({','.join(ids)})""", db="n8n_db")
        res = subprocess.run([*COMPOSE, "exec", "-T", "n8n", "node", "-e", FLATTED_DECODER],
                             cwd=ROOT, input=rows, capture_output=True, text=True, check=True)
        return json.loads(res.stdout)
    except (subprocess.CalledProcessError, json.JSONDecodeError) as e:
        print(f"  token usage unavailable: {e}", file=sys.stderr)
        return {}


# Normalized data in cv_db (what the API will serve): text values that still contain a line break.
HYGIENE_TABLES = ["candidates", "educations", "experiences", "projects", "certifications",
                  "candidate_languages", "candidate_skills"]


def db_hygiene(fx):
    shas = ",".join(f"'{f['sha']}'" for f in fx)
    parts = []
    for t in HYGIENE_TABLES:
        join = "" if t == "candidates" else f"JOIN {t} x ON x.candidate_id = c.id"
        row = "c" if t == "candidates" else "x"
        parts.append(f"""SELECT '{t}' AS tbl, e.key AS col, count(*) AS n
            FROM cv_documents d JOIN candidates c ON c.document_id = d.id {join},
                 jsonb_each_text(to_jsonb({row})) e
            WHERE d.file_sha256 IN ({shas}) AND e.value ~ '[\r\n]'
            GROUP BY e.key""")
    rows = sql(f"SELECT coalesce(json_agg(h ORDER BY tbl, col), '[]') FROM ({' UNION ALL '.join(parts)}) h")
    return json.loads(rows)


def replay(fx):
    shas = ",".join(f"'{f['sha']}'" for f in fx)
    print(f"replay of the stored LLM outputs of the test documents (0 LLM call)")
    rows = json.loads(sql(f"""
        SELECT coalesce(json_agg(x), '[]') FROM (
          SELECT d.file_name, r.status
          FROM cv_documents d CROSS JOIN LATERAL replay_extraction(d.id) r
          WHERE d.file_sha256 IN ({shas}) AND d.status IN ('done', 'needs_review')
          ORDER BY d.id) x"""))
    for r in rows:
        print(f"  {r['file_name']:40} → {r['status']}")


def run_pipeline(fx, interval, timeout=600):
    shas = ",".join(f"'{f['sha']}'" for f in fx)
    print(f"reset of the {len(fx)} test documents (and only them)")
    sql(f"DELETE FROM cv_documents WHERE file_sha256 IN ({shas})")
    for f in fx:
        for folder in ["inbox", "processed", "failed"]:
            for p in (DATA / folder).glob(f"*{f['name']}.pdf"):
                p.unlink()
    time.sleep(3)
    for n, f in enumerate(fx, 1):
        shutil.copy(f["pdf"], DATA / "inbox" / f["pdf"].name)
        print(f"  dropped {n:2}/{len(fx)} {f['name']}")
        if n < len(fx):
            time.sleep(interval)
    start = time.time()
    while time.time() - start < timeout:
        done = int(sql(f"SELECT count(*) FROM cv_documents WHERE file_sha256 IN ({shas}) "
                       f"AND status IN ('done', 'needs_review', 'failed')"))
        print(f"\r  finished {done}/{len(fx)}", end="", flush=True)
        if done == len(fx):
            print(); return
        time.sleep(3)
    print(f"\n  timeout after {timeout}s: evaluating what is there")


# ----------------------------------------------------------------------------------------------
# Report
# ----------------------------------------------------------------------------------------------
def pct(x):
    return f"{100 * x:.1f} %"


def layouts():
    spec = json.loads((FIXTURES / "generator" / "layouts.json").read_text())
    return {k: v["layout"] + (f" ({v['lang']})" if v["lang"] != "fr" else "") for k, v in spec.items()
            if not k.startswith("_")}


def report(fx, outputs, label, usage=None, hygiene=None):
    usage, hygiene = usage or {}, hygiene or []
    lay = layouts()
    per_cv, all_scores, by_layout = [], [], {}
    for f in fx:
        o = outputs.get(f["sha"]) or {}
        sc = score_cv(f["expected"], o.get("output"))
        all_scores.append(sc)
        s = section_scores(sc)
        c = sum(v[0] for v in sc.fields.values()); t = sum(v[1] for v in sc.fields.values())
        layout = lay.get(f["name"], "écrit à la main")
        by_layout.setdefault(layout, []).append(sc)
        per_cv.append({"name": f["name"], "layout": layout, "status": o.get("status", "absent"),
                       "fields": f"{c}/{t}", "score": c / t, "skills_f1": s["skills"]["score"],
                       "duration_ms": o.get("duration_ms"), "replayed": o.get("replayed"),
                       "usage": usage.get(o.get("execution_id") or ""), "errors": sc.errors})
    total = merge(all_scores)
    sections = section_scores(total)
    versions = sorted({(o.get("prompt_version"), o.get("llm_model")) for o in outputs.values()}, key=str)
    main_ok = all(sections[k]["score"] >= TARGET for k in MAIN_SECTIONS)

    md = [f"# Évaluation de l'extraction — {label}", "",
          f"- Date : {dt.datetime.now():%Y-%m-%d %H:%M}",
          f"- Prompt / modèle : {', '.join(f'{p} / {m}' for p, m in versions)}",
          f"- CV évalués : {len(fx)} (règles : `docs/ANNOTATION_GUIDE.md`)",
          f"- **Objectif ≥ {pct(TARGET)} sur chaque rubrique principale : {'ATTEINT' if main_ok else 'NON ATTEINT'}**",
          "", "## Score par rubrique", "",
          "| Rubrique | Score | Détail | Champs renseignés seuls | Éléments en trop |", "|---|---|---|---|---|"]
    for k in MAIN_SECTIONS + [s for s in sections if s not in MAIN_SECTIONS]:
        v = sections[k]
        star = " ★" if k in MAIN_SECTIONS else ""
        if "precision" in v:
            md.append(f"| {k}{star} | **{pct(v['score'])}** (F1) | précision {pct(v['precision'])}, "
                      f"rappel {pct(v['recall'])} | | |")
        else:
            md.append(f"| {k}{star} | **{pct(v['score'])}** | {v['correct']}/{v['total']} | "
                      f"{pct(v['informative'])} | {v['extra_items']} |")
    if total.skill_categories[1]:
        md.append(f"| skills.category | {pct(total.skill_categories[0] / total.skill_categories[1])} | "
                  f"{total.skill_categories[0]}/{total.skill_categories[1]} | | |")
    if total.free:
        ok = sum(s >= 0.9 for s in total.free)
        md.append(f"| textes libres (résumé, descriptions) | {pct(ok / len(total.free))} ≥ 0,9 | "
                  f"similarité moyenne {sum(total.free) / len(total.free):.3f} | | |")
    md += ["", "★ rubrique principale (objectif)", "", "## Par CV", "",
           "| CV | Mise en page | Statut | Champs | Score | Compétences (F1) | Durée | Tokens entrée / sortie |",
           "|---|---|---|---|---|---|---|---|"]
    for r in per_cv:
        u = r["usage"]
        tok = f"{u['input_tokens']} / {u['output_tokens']}" + (f" ({u['calls']} appels)" if u["calls"] > 1 else "") \
            if u and u["calls"] else "n/d"
        md.append(f"| {r['name']} | {r['layout']} | {r['status']} | {r['fields']} | {pct(r['score'])} | "
                  f"{pct(r['skills_f1'])} | {(r['duration_ms'] or 0) / 1000:.1f} s | {tok} |")
    measured = [r["usage"] for r in per_cv if r["usage"] and r["usage"]["calls"]]
    md += ["", "## Consommation LLM", ""]
    if measured:
        n = len(measured)
        md += [f"- Mesurée sur {n}/{len(per_cv)} CV (données d'exécution n8n, conservées 7 jours)",
               f"- Appels LLM : {sum(u['calls'] for u in measured)}",
               f"- Tokens par CV (moyenne) : entrée {sum(u['input_tokens'] for u in measured) / n:.0f}, "
               f"sortie {sum(u['output_tokens'] for u in measured) / n:.0f}",
               f"- Tokens au total : {sum(u['input_tokens'] + u['output_tokens'] for u in measured)}"]
    else:
        md.append("- Non disponible (exécutions n8n purgées ou introuvables)")
    if any(r["replayed"] for r in per_cv):
        md.append("- Données en base issues d'un **rejeu** (`replay_extraction`) : la consommation est celle "
                  "de l'appel LLM d'origine")
    md += ["", "## Hygiène des données normalisées (cv_db)", "",
           "Valeurs stockées qui contiennent encore un retour à la ligne (la note ci-dessus porte sur la "
           "sortie brute du LLM ; ceci porte sur ce que l'API servira).", ""]
    if hygiene:
        md += ["| Table | Colonne | Valeurs |", "|---|---|---|"] + \
              [f"| {h['tbl']} | {h['col']} | {h['n']} |" for h in hygiene]
    else:
        md.append("**Aucune.**")
    md += ["", "## Par mise en page", "", "| Mise en page | CV | Score |", "|---|---|---|"]
    for layout, scs in sorted(by_layout.items()):
        m = merge(scs); c = sum(v[0] for v in m.fields.values()); t = sum(v[1] for v in m.fields.values())
        md.append(f"| {layout} | {len(scs)} | {pct(c / t)} |")
    md += ["", "## Erreurs", ""]
    for r in per_cv:
        if r["errors"]:
            md.append(f"### {r['name']}")
            for section, path, e, g in r["errors"]:
                md.append(f"- `{path or section}` — attendu : `{json.dumps(e, ensure_ascii=False)}` · "
                          f"obtenu : `{json.dumps(g, ensure_ascii=False)}`")
            md.append("")
    data = {"label": label, "date": dt.datetime.now().isoformat(timespec="seconds"), "versions": versions,
            "target": TARGET, "main_sections": MAIN_SECTIONS, "target_reached": main_ok, "sections": sections,
            "db_hygiene": hygiene,
            "per_cv": [{k: v for k, v in r.items() if k != "errors"} | {"errors": [list(x) for x in r["errors"]]}
                       for r in per_cv],
            "outputs": {f["name"]: (outputs.get(f["sha"]) or {}).get("output") for f in fx}}
    return "\n".join(md) + "\n", data, sections, main_ok


# ----------------------------------------------------------------------------------------------
# Self-test of the scoring (no database)
# ----------------------------------------------------------------------------------------------
def self_test():
    import copy
    exp = json.loads((FIXTURES / "expected" / "cv_02_two_columns.json").read_text())
    s = section_scores(score_cv(exp, exp))
    assert all(v["score"] == 1.0 for v in s.values()), s
    got = copy.deepcopy(exp)
    got["candidate"]["github_url"] = "https://github.com/camille-lefevre-\nexemple/"   # same URL → correct
    got["candidate"]["summary"] = got["candidate"]["summary"].replace(" à ", " à\n")   # line break → same text
    got["candidate"]["email"] = "other@example.test"                                  # 1 error
    got["experiences"].reverse()                                                      # order ignored
    got["educations"].pop()                                                           # 10 fields missing
    got["skills"].append({"name": "Cobol", "category": "programming_language"})       # 1 false positive
    got["experiences"][0]["period_raw"] = got["experiences"][0]["period_raw"].replace("–", "-")  # dash ignored
    sc = score_cv(exp, got); s = section_scores(sc)
    assert s["identity"]["correct"] == s["identity"]["total"] - 1, s["identity"]
    assert s["experiences"]["score"] == 1.0, s["experiences"]
    assert s["educations"]["correct"] == 10 and s["educations"]["total"] == 20, s["educations"]
    assert s["skills"]["fp"] == 1 and s["skills"]["fn"] == 0, s["skills"]
    assert all(x >= 0.99 for x in sc.free), sc.free
    print("self-test OK: identical → 100 %; URL/line break/dash/order normalized; "
          "1 wrong email, 1 missing education, 1 extra skill detected")


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    mode = ap.add_mutually_exclusive_group()
    mode.add_argument("--run", action="store_true")
    mode.add_argument("--replay", action="store_true")
    ap.add_argument("--interval", type=float, default=5.0)
    ap.add_argument("--label", default=None)
    ap.add_argument("--self-test", action="store_true")
    ap.add_argument("--no-report", action="store_true")
    args = ap.parse_args()
    if args.self_test:
        self_test(); return 0
    if CV_ENV != "test" or ENV.get("CV_ENV") != "test":
        print(f"REFUSED on '{CV_ENV}': the evaluation resets and re-ingests the test CVs.\n"
              f"Run it on the test environment:  CV_ENV=test {sys.argv[0]} {' '.join(sys.argv[1:])}", file=sys.stderr)
        return 3
    fx = fixtures()
    if args.run:
        run_pipeline(fx, args.interval)
    elif args.replay:
        replay(fx)
    outputs = load_outputs(fx)
    prompts = sorted({o.get("prompt_version") or "none" for o in outputs.values()})
    label = args.label or "_".join(prompts)
    hygiene = db_hygiene(fx)
    md, data, sections, ok = report(fx, outputs, label, token_usage(outputs), hygiene)
    print()
    for k in MAIN_SECTIONS:
        print(f"  {k:12} {pct(sections[k]['score']):>8}  {'OK' if sections[k]['score'] >= TARGET else 'below target'}")
    if not args.no_report:
        REPORTS.mkdir(parents=True, exist_ok=True)
        stem = f"eval_{dt.datetime.now():%Y%m%d-%H%M}_{label}"
        (REPORTS / f"{stem}.md").write_text(md)
        (REPORTS / f"{stem}.json").write_text(json.dumps(data, ensure_ascii=False, indent=1, default=str) + "\n")
        print(f"\nreport: tests/reports/{stem}.md")
    print(f"stored values with a line break (cv_db): {sum(h['n'] for h in hygiene)}")
    print(f"target ≥ {pct(TARGET)} on main sections: {'REACHED' if ok else 'NOT REACHED'}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
