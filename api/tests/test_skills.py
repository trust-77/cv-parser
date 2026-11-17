"""GET /api/v1/skills: the autocomplete source of the dashboard filter."""


def test_lists_every_used_skill_with_its_candidate_count(client, auth, expected):
    skills = client.get("/api/v1/skills", headers=auth).json()
    counts = {s["name"]: s["count"] for s in skills}
    git = sum(1 for cv in expected.values() if "git" in {x["name"].lower() for x in cv["skills"]})
    assert counts["git"] == git
    assert [s["count"] for s in skills] == sorted((s["count"] for s in skills), reverse=True)
    assert all(s["count"] >= 1 for s in skills)          # only skills present in at least one CV


def test_search_matches_names_and_aliases(client, auth):
    by_alias = {s["name"] for s in client.get("/api/v1/skills", headers=auth, params={"q": "js"}).json()}
    assert "javascript" in by_alias                     # alias "js" → javascript
    assert {s["name"] for s in client.get("/api/v1/skills", headers=auth, params={"q": "POST"}).json()} >= {"postgresql"}
    assert client.get("/api/v1/skills", headers=auth, params={"q": "%"}).json() == []   # wildcard is literal


def test_limit(client, auth):
    assert len(client.get("/api/v1/skills", headers=auth, params={"limit": 3}).json()) == 3
    assert client.get("/api/v1/skills", headers=auth, params={"limit": 0}).status_code == 422
