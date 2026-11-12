"""GET /api/v1/candidates and /api/v1/candidates/{id}: expectations computed from the ground truth."""
import pytest

from tests.conftest import LEVEL_RANK

URL = "/api/v1/candidates"


def get(client, auth, **params):
    r = client.get(URL, headers=auth, params=params)
    assert r.status_code == 200, r.text
    return r.json()


def names_of(ids, items):
    by_id = {v: k for k, v in ids.items()}
    return {by_id[i["id"]] for i in items}


def all_items(client, auth, **params):
    return get(client, auth, page_size=100, **params)["items"]


# --- pagination ------------------------------------------------------------------------------------
def test_lists_every_ingested_candidate_and_nothing_else(client, auth, ids):
    page = get(client, auth, page_size=100)
    assert page["total"] == len(ids) == 10          # failed and purged documents have no candidate
    assert names_of(ids, page["items"]) == set(ids)


def test_pages_cover_the_list_without_overlap(client, auth, ids):
    seen = []
    for p in range(1, 5):
        page = get(client, auth, page=p, page_size=3)
        assert page["total"] == 10 and page["pages"] == 4
        seen += [i["id"] for i in page["items"]]
    assert sorted(seen) == sorted(ids.values())
    assert get(client, auth, page=5, page_size=3)["items"] == []


@pytest.mark.parametrize("params", [{"page": 0}, {"page_size": 0}, {"page_size": 101}, {"sort": "random"},
                                    {"language": "EN"}, {"min_level": "B2"}, {"status": "failed"},
                                    {"min_years": -1}, {"profile_category": "Data Science"}])
def test_invalid_parameters_are_422(client, auth, params):
    assert client.get(URL, headers=auth, params=params).status_code == 422


# --- sorting ---------------------------------------------------------------------------------------
def test_sort_by_name(client, auth):
    names = [(i["last_name"] or "").lower() for i in all_items(client, auth, sort="name")]
    assert names == sorted(names)


def test_sort_by_experience_nulls_last(client, auth):
    years = [i["years_of_experience"] for i in all_items(client, auth, sort="experience_desc")]
    known = [y for y in years if y is not None]
    assert known == sorted(known, reverse=True) and years[:len(known)] == known


# --- filters ---------------------------------------------------------------------------------------
def skills_of(cv):
    return {" ".join(s["name"].split()).lower() for s in cv["skills"]}


def test_search_by_name(client, auth, ids, expected):
    last = expected["cv_03_trap"]["candidate"]["last_name"]
    assert names_of(ids, all_items(client, auth, q=last.lower())) == {"cv_03_trap"}


def test_search_wildcards_are_literal(client, auth):
    assert get(client, auth, q="%")["total"] == 0 and get(client, auth, q="_")["total"] == 0


def test_filter_all_skills_required(client, auth, ids, expected):
    want = {n for n, cv in expected.items() if {"python", "docker"} <= skills_of(cv)}
    assert want, "the fixtures must contain a python + docker profile"
    assert names_of(ids, all_items(client, auth, skill=["Python", "docker"])) == want


def test_filter_skill_resolves_aliases(client, auth, ids):
    by_alias = names_of(ids, all_items(client, auth, skill="JS"))
    assert "cv_03_trap" in by_alias
    assert by_alias == names_of(ids, all_items(client, auth, skill="javascript"))


def test_filter_profile_categories_or(client, auth, ids, expected):
    want = {n for n, cv in expected.items() if cv["candidate"]["profile_category"] in ("data", "devops")}
    assert names_of(ids, all_items(client, auth, profile_category=["data", "devops"])) == want


def test_filter_language_with_min_level(client, auth, ids, expected):
    want = {n for n, cv in expected.items()
            if any(l["language_code"] == "en" and LEVEL_RANK.get(l["level"], 0) >= LEVEL_RANK["B2"]
                   for l in cv["languages"])}
    got = names_of(ids, all_items(client, auth, language="en", min_level="B2"))
    assert got == want
    assert got < names_of(ids, all_items(client, auth, language="en"))   # the level actually filters


def test_filter_min_years(client, auth):
    every = all_items(client, auth)
    some = all_items(client, auth, min_years=5)
    assert all(i["years_of_experience"] >= 5 for i in some)
    assert len(some) == sum(1 for i in every if (i["years_of_experience"] or 0) >= 5)


def test_filter_status(client, auth):
    assert get(client, auth, status="done")["total"] == 10
    assert get(client, auth, status="needs_review")["total"] == 0


# --- detail ----------------------------------------------------------------------------------------
@pytest.mark.parametrize("name", ["cv_01_single_column", "cv_02_two_columns", "cv_03_trap",
                                  "cv_06_english_devops", "cv_07_table_design", "cv_08_two_pages_management",
                                  "cv_09_compact_junior", "cv_10_sidebar_mobile_freelance",
                                  "cv_11_sidebar_right_fullstack", "cv_12_other_profile"])
def test_detail_matches_ground_truth(client, auth, ids, expected, name):
    cv, d = expected[name], client.get(f"{URL}/{ids[name]}", headers=auth).json()
    c = cv["candidate"]
    assert (d["first_name"], d["last_name"], d["contact"]["email"]) == (c["first_name"], c["last_name"], c["email"])
    assert d["location"] == {k: c["location"][k] for k in ("city", "country", "country_code")}
    assert d["profile_category"] == c["profile_category"]
    # partial dates come back exactly in the contract format ("2019", "2020-03")
    for section, keys in (("educations", ("degree", "field_of_study", "start_date", "end_date", "is_current")),
                          ("experiences", ("job_title", "company", "employment_type", "start_date",
                                           "end_date", "is_current"))):
        assert [{k: x[k] for k in keys} for x in d[section]] == [{k: x[k] for k in keys} for x in cv[section]]
    assert [(x["name"], x["issued_date"]) for x in d["certifications"]] == \
           [(x["name"], x["issued_date"]) for x in cv["certifications"]]
    assert [(l["language_code"], l["level"]) for l in d["languages"]] == \
           [(l["language_code"], l["level"]) for l in cv["languages"]]
    assert {s["raw_name"] for s in d["skills"]} <= {s["name"] for s in cv["skills"]}
    assert d["interests"] == cv["interests"]
    assert d["document"]["status"] == "done" and d["document"]["review_reasons"] == []
    assert d["extraction"]["prompt_version"] == "expected_json" and d["extraction"]["is_replay"] is False


def test_detail_skills_are_normalized(client, auth, ids):
    skills = client.get(f"{URL}/{ids['cv_03_trap']}", headers=auth).json()["skills"]
    by_name = {s["name"]: s["raw_name"] for s in skills}
    # 9 raw skills, duplicates merged (JS/JavaScript, PostgreSQL/Postgres, Python/python), first occurrence kept
    assert by_name["javascript"] == "JS" and by_name["postgresql"] == "PostgreSQL" and len(skills) == 6


@pytest.mark.parametrize("cid, code", [(999999, 404), (0, 422), ("abc", 422)])
def test_detail_errors(client, auth, cid, code):
    assert client.get(f"{URL}/{cid}", headers=auth).status_code == code
