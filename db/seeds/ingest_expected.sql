-- Ingests ONE ground-truth JSON (tests/fixtures/expected/<name>.json) through the pipeline's SQL API,
-- exactly as n8n would with a perfect LLM: register_document → start_extraction → ingest_cv.
-- Deterministic test data, no LLM call. Throwaway databases only (pg_read_file needs a superuser).
-- Usage: psql -v name=cv_01_single_column -f ingest_expected.sql   (fixtures mounted on /fixtures)
\set ON_ERROR_STOP on
SELECT document_id AS seed_doc
  FROM register_document(:'name' || '.pdf', encode(sha256(convert_to(:'name', 'UTF8')), 'hex'), 1000,
                         'seed-' || :'name') \gset
SELECT run_id AS seed_run
  FROM start_extraction(:seed_doc, repeat('texte de CV fictif ', 20), 'seed', 'ground-truth', 'expected_json',
                        '1.1.0', 'seed-' || :'name') \gset
SELECT status FROM ingest_cv(:seed_run, pg_read_file('/fixtures/expected/' || :'name' || '.json')::jsonb);
