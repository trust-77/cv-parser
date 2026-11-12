"""GET /api/v1/stats/overview and /api/v1/taxonomies: internal consistency + ground truth."""
import pytest


@pytest.fixture(scope="module")
def stats(client, auth):
    r = client.get("/api/v1/stats/overview", headers=auth)
    assert r.status_code == 200, r.text
    return r.json()


def counts(rows):
    return {r["key"]: r["count"] for r in rows}


def test_documents_by_status(stats):
    assert [r["key"] for r in stats["documents_by_status"]] == \
           ["received", "processing", "done", "needs_review", "failed", "purged"]
    by = counts(stats["documents_by_status"])
    assert (by["done"], by["failed"], by["purged"], by["processing"]) == (10, 1, 1, 0)


def test_profiles_match_ground_truth(stats, expected):
    assert stats["candidates_total"] == len(expected)
    assert sum(r["count"] for r in stats["profiles"]) == stats["candidates_total"]
    want: dict = {}
    for cv in expected.values():
        want[cv["candidate"]["profile_category"]] = want.get(cv["candidate"]["profile_category"], 0) + 1
    assert {k: v for k, v in counts(stats["profiles"]).items() if v} == want
    assert all(r["label"] for r in stats["profiles"] if r["key"])        # labels for the dashboard


def test_top_skills(client, auth, stats, expected):
    top = stats["top_skills"]
    assert len(top) == 10 and [s["count"] for s in top] == sorted((s["count"] for s in top), reverse=True)
    git = sum(1 for cv in expected.values() if "git" in {s["name"].lower() for s in cv["skills"]})
    assert {s["name"]: s["count"] for s in top}["git"] == git
    assert len(client.get("/api/v1/stats/overview", headers=auth, params={"top_skills": 3}).json()["top_skills"]) == 3
    assert client.get("/api/v1/stats/overview", headers=auth, params={"top_skills": 51}).status_code == 422


def test_languages(stats, expected):
    fr = sum(1 for cv in expected.values() if any(l["language_code"] == "fr" for l in cv["languages"]))
    langs = {l["language_code"]: l for l in stats["languages"]}
    assert langs["fr"]["candidates"] == fr
    assert all(l["candidates"] == sum(x["count"] for x in l["levels"]) for l in stats["languages"])


def test_brackets_cover_every_candidate(stats, expected):
    for key in ("age_brackets", "experience_brackets"):
        rows = stats[key]
        assert sum(r["count"] for r in rows) == stats["candidates_total"]
        assert rows[-1]["key"] is None                               # "unknown" always last
    assert [r["key"] for r in stats["age_brackets"]] == ["<25", "25-34", "35-44", "45-54", "55+", None]
    no_birth = sum(1 for cv in expected.values() if cv["candidate"]["birth_date"] is None)
    assert counts(stats["age_brackets"])[None] == no_birth
    assert stats["unknown_age_share"] == round(no_birth / len(expected), 3)


def test_taxonomies(client, auth):
    t = client.get("/api/v1/taxonomies", headers=auth).json()
    assert len(t["profile_categories"]) == 9 and {"code": "backend", "label": "Backend"} in t["profile_categories"]
    assert [l["code"] for l in t["language_levels"]] == ["A1", "A2", "B1", "B2", "C1", "C2", "native"]
    assert {e["code"] for e in t["employment_types"]} == \
           {"full_time", "part_time", "internship", "apprenticeship", "freelance", "other"}
