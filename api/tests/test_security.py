"""Authentication (ADR-030) and database privileges (ADR-015, ADR-029)."""
import psycopg
import pytest
from pydantic import ValidationError

from app.config import Settings, get_settings

PROTECTED = ["/api/v1/candidates", "/api/v1/candidates/1", "/api/v1/stats/overview", "/api/v1/taxonomies",
             "/api/v1/skills"]


@pytest.mark.parametrize("url", PROTECTED)
def test_missing_key_is_401(client, url):
    r = client.get(url)
    assert r.status_code == 401 and r.headers["www-authenticate"] == "APIKey"


@pytest.mark.parametrize("url", PROTECTED)
def test_wrong_key_of_same_length_is_401(client, url):
    good = get_settings().key.get_secret_value()
    r = client.get(url, headers={"X-API-Key": "x" * len(good)})
    assert r.status_code == 401


def test_health_docs_and_openapi_are_public(client):
    assert client.get("/health").json() == {"status": "ok", "database": "ok"}
    assert client.get("/docs").status_code == 200
    spec = client.get("/openapi.json").json()
    assert spec["components"]["securitySchemes"]["APIKeyHeader"] == {
        "type": "apiKey", "in": "header", "name": "X-API-Key",
        "description": "Clé d'API (variable CV_API_KEY du fichier .env)"}


def test_weak_key_refused_at_startup():
    with pytest.raises(ValidationError, match="at least 32 characters"):
        Settings(key="change-me", db_password="x")


def test_api_sessions_are_read_only(client, auth):
    with psycopg.connect(get_settings().conninfo()) as conn:
        assert conn.execute("SHOW default_transaction_read_only").fetchone()[0] == "on"
        with pytest.raises(psycopg.errors.ReadOnlySqlTransaction):
            conn.execute("CREATE TEMP TABLE t (x int)")


@pytest.mark.parametrize("stmt", [
    "SELECT raw_text FROM cv_documents",
    "SELECT raw_llm_output FROM extraction_runs",
    "SELECT * FROM cv_documents",                        # SELECT * includes raw_text → refused
    "UPDATE candidates SET first_name = 'x'",
    "DELETE FROM skills",
    "SELECT * FROM purge_candidate(1)",
    "SELECT * FROM replay_extraction(1)",
])
def test_api_role_cannot_read_raw_data_nor_write(raw_conn, stmt):
    with pytest.raises(psycopg.errors.InsufficientPrivilege):
        raw_conn.execute(stmt)


def test_no_raw_data_in_responses(client, auth, ids):
    for cid in ids.values():
        body = client.get(f"/api/v1/candidates/{cid}", headers=auth).text
        assert "raw_text" not in body and "raw_llm_output" not in body
