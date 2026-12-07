-- Tests of 005_robustness.sql: stale processing recovery, mark_failed returning the file name.
\set ON_ERROR_STOP on
\set QUIET on
\o /dev/null

BEGIN;
\ir _helpers.sql

-- ---------------------------------------------------------------------------
-- 1. A document stuck in 'processing' (n8n crashed) is recovered after 30 minutes
-- ---------------------------------------------------------------------------
SELECT pg_temp.new_run('stuck');      -- registered + running run, execution 'exec-stuck'
SELECT pg_temp.new_run('busy');       -- same, but recent

-- age 'stuck' by 31 minutes (replica mode disables the updated_at trigger for this test only)
SET LOCAL session_replication_role = replica;
UPDATE cv_documents SET updated_at = now() - interval '31 minutes' WHERE id = pg_temp.doc('stuck');
SET LOCAL session_replication_role = origin;

SELECT pg_temp.ok('stale: document processing for 31 min → retry, same document',
    (SELECT (document_id, outcome) FROM register_document('stuck.pdf', pg_temp.sha('stuck'), 1000, 'exec-stuck-2'))
        = (pg_temp.doc('stuck'), 'retry'::text));
SELECT pg_temp.ok('stale: the orphan run is closed as failed with a "stale" message',
    (SELECT status = 'failed' AND error_message LIKE 'stale:%' AND finished_at IS NOT NULL
       FROM extraction_runs WHERE document_id = pg_temp.doc('stuck') ORDER BY id LIMIT 1));
SELECT pg_temp.ok('stale: document back to processing with the new execution id',
    (SELECT status = 'processing' AND last_execution_id = 'exec-stuck-2'
       FROM cv_documents WHERE id = pg_temp.doc('stuck')));
SELECT pg_temp.ok('stale: a new extraction can start (no more running run)',
    (SELECT outcome FROM start_extraction(pg_temp.doc('stuck'), repeat('texte de CV ', 50), 'test', 'm',
                                          'extract_cv.v2', '1.1.0', 'exec-stuck-2')) = 'started');
SELECT pg_temp.ok('stale: a document processing for less than 30 min stays a duplicate',
    (SELECT outcome FROM register_document('busy.pdf', pg_temp.sha('busy'), 1000, 'exec-busy-2')) = 'duplicate'
    AND (SELECT status FROM extraction_runs WHERE document_id = pg_temp.doc('busy')) = 'running');

-- ---------------------------------------------------------------------------
-- 2. mark_failed returns the document AND its file name (the error workflow moves the file)
-- ---------------------------------------------------------------------------
SELECT pg_temp.ok('mark_failed: returns (document_id, file_name)',
    (SELECT (document_id, file_name) FROM mark_failed('exec-busy', 'boom'))
        = (pg_temp.doc('busy'), 'busy.pdf'::text));
SELECT pg_temp.ok('mark_failed: unknown execution → no row',
    NOT EXISTS (SELECT 1 FROM mark_failed('exec-unknown', 'boom')));

-- ---------------------------------------------------------------------------
-- 3. Privileges survive the DROP/CREATE of mark_failed
-- ---------------------------------------------------------------------------
SELECT pg_temp.ok('privileges: cv_ingest can execute the new mark_failed',
    has_function_privilege('cv_ingest', 'mark_failed(text, text, jsonb, jsonb)', 'EXECUTE'));
SELECT pg_temp.ok('privileges: PUBLIC cannot (default privileges of cv_owner applied)',
    NOT has_function_privilege('cv_api', 'mark_failed(text, text, jsonb, jsonb)', 'EXECUTE'));
SELECT pg_temp.ok('privileges: the new function belongs to cv_owner',
    (SELECT pg_get_userbyid(proowner) FROM pg_proc WHERE proname = 'mark_failed') = 'cv_owner');

SELECT pg_temp.finish();
ROLLBACK;
