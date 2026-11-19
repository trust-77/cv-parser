"""Documents to handle and the two actions (ADR-038). These tests WRITE: scripts/check_api.sh runs them last,
after seeding three needs_review documents for them (review-approve, review-delete, ../evil.pdf)."""
from pathlib import Path

import psycopg
import pytest

from app.config import get_settings

pytestmark = pytest.mark.actions


def document(file_name: str) -> dict:
    with psycopg.connect(get_settings().conninfo()) as conn:
        row = conn.execute("""SELECT d.id, c.id FROM cv_documents d LEFT JOIN candidates c ON c.document_id = d.id
                              WHERE d.file_name = %s""", (file_name,)).fetchone()
    assert row, f"seed missing: {file_name}"
    return {"id": row[0], "candidate_id": row[1]}


def failed_id(client, auth) -> int:
    return client.get("/api/v1/documents", headers=auth, params={"status": "failed"}).json()["items"][0]["id"]


def test_lists_the_documents_to_handle(client, auth):
    items = client.get("/api/v1/documents", headers=auth).json()["items"]
    assert {i["status"] for i in items} == {"needs_review", "failed"}
    assert all(i["candidate_id"] is None for i in items if i["status"] == "failed")      # nothing extracted
    assert all(i["candidate_id"] and i["reasons"] for i in items if i["status"] == "needs_review")
    only = client.get("/api/v1/documents", headers=auth, params={"status": "needs_review"}).json()["items"]
    assert {i["status"] for i in only} == {"needs_review"}


def test_approve_turns_a_review_into_done(client, auth):
    doc = document("review-approve.pdf")
    r = client.post(f"/api/v1/documents/{doc['id']}/approve", headers=auth)
    assert r.json() == {"document_id": doc["id"], "status": "done", "file_removed": None}
    detail = client.get(f"/api/v1/candidates/{doc['candidate_id']}", headers=auth).json()["document"]
    assert detail["status"] == "done" and detail["reviewed_at"] and detail["review_reasons"]   # what was checked
    assert client.post(f"/api/v1/documents/{doc['id']}/approve", headers=auth).status_code == 409   # already done


def test_approve_refuses_unknown_and_failed_documents(client, auth):
    assert client.post("/api/v1/documents/999999/approve", headers=auth).status_code == 404
    assert client.post(f"/api/v1/documents/{failed_id(client, auth)}/approve", headers=auth).status_code == 409


def test_delete_removes_the_data_and_the_pdf(client, auth):
    doc = document("review-delete.pdf")
    processed = Path(get_settings().data_dir, "processed")
    processed.mkdir(parents=True, exist_ok=True)
    pdf = processed / f"{doc['id']}_review-delete.pdf"
    pdf.write_bytes(b"%PDF-1.4 fictitious")
    r = client.delete(f"/api/v1/documents/{doc['id']}", headers=auth)
    assert r.json() == {"document_id": doc["id"], "status": "deleted", "file_removed": True}
    assert not pdf.exists()
    assert client.get(f"/api/v1/candidates/{doc['candidate_id']}", headers=auth).status_code == 404
    assert client.delete(f"/api/v1/documents/{doc['id']}", headers=auth).status_code == 404


def test_delete_refuses_a_failed_document(client, auth):
    assert client.delete(f"/api/v1/documents/{failed_id(client, auth)}", headers=auth).status_code == 409


def test_delete_never_touches_a_file_outside_processed(client, auth):
    outside = Path(get_settings().data_dir, "evil.pdf")
    outside.parent.mkdir(parents=True, exist_ok=True)
    outside.write_bytes(b"must survive")
    r = client.delete(f"/api/v1/documents/{document('../evil.pdf')['id']}", headers=auth)
    assert r.status_code == 200 and r.json()["file_removed"] is False   # the data is deleted, the path is refused
    assert outside.exists()


@pytest.mark.parametrize("method, url", [("post", "/api/v1/documents/1/approve"), ("delete", "/api/v1/documents/1"),
                                         ("get", "/api/v1/documents")])
def test_actions_require_the_api_key(client, method, url):
    assert getattr(client, method)(url).status_code == 401
