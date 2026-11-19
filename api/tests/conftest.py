"""Test fixtures. Run by scripts/check_api.sh: a throwaway cv_db seeded with the ground-truth JSON of
tests/fixtures/expected (mounted on /fixtures), the API connected as cv_api_user."""
import json
from pathlib import Path

import psycopg
import pytest
from fastapi.testclient import TestClient
from psycopg.rows import dict_row

from app.config import get_settings
from app.main import app

EXPECTED_DIR = Path("/fixtures/expected")


def pytest_configure(config):
    config.addinivalue_line("markers", "actions: write tests (approve / delete), run last by scripts/check_api.sh "
                                       "on documents seeded for them")
LEVEL_RANK = {"A1": 1, "A2": 2, "B1": 3, "B2": 4, "C1": 5, "C2": 6, "native": 7}


@pytest.fixture(scope="session")
def client():
    with TestClient(app) as c:      # "with" runs the lifespan (pool opened, settings validated)
        yield c


@pytest.fixture(scope="session")
def auth():
    return {"X-API-Key": get_settings().key.get_secret_value()}


@pytest.fixture(scope="session")
def expected():
    """name → ground-truth JSON (what was ingested)."""
    return {p.stem: json.loads(p.read_text()) for p in sorted(EXPECTED_DIR.glob("*.json"))}


@pytest.fixture(scope="session")
def ids(expected):
    """name → candidate id, read directly as cv_api_user."""
    with psycopg.connect(get_settings().conninfo(), row_factory=dict_row) as conn:
        rows = conn.execute("SELECT id, file_name FROM v_candidates").fetchall()
    out = {r["file_name"].removesuffix(".pdf"): r["id"] for r in rows}
    assert set(out) == set(expected), "seed and fixtures differ"
    return out


@pytest.fixture
def raw_conn():
    """cv_api_user WITHOUT the read-only session option: shows what the ROLE itself allows."""
    s = get_settings()
    with psycopg.connect(host=s.db_host, port=s.db_port, dbname=s.db_name, user=s.db_user,
                         password=s.db_password.get_secret_value()) as conn:
        yield conn
