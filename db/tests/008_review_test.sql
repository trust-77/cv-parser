-- Tests of 008_document_review.sql: approve / delete a processed document, statuses, privileges.
\set ON_ERROR_STOP on
\set QUIET on
\o /dev/null

BEGIN;
\ir _helpers.sql

-- a needs_review document (the full fixture carries an LLM warning) and a done one
CREATE TEMP TABLE fx AS SELECT pg_read_file('/fixtures/contract/valid/full.json')::jsonb AS payload;
SELECT ingest_cv(pg_temp.new_run('review-me'), (SELECT payload FROM fx)) \gset ignore_
SELECT ingest_cv(pg_temp.new_run('delete-me'), (SELECT payload FROM fx)) \gset ignore_
SELECT ingest_cv(pg_temp.new_run('done-one'), jsonb_set((SELECT payload FROM fx), '{warnings}', '[]')) \gset ignore_
SELECT pg_temp.new_run('busy') \gset ignore_                           -- still processing
SELECT outcome FROM start_extraction(
    (SELECT document_id FROM register_document('scan.pdf', pg_temp.sha('scan'), 1, 'exec-scan')),
    '', 't', 'm', 'v', '1.1.0', 'exec-scan') \gset ignore_             -- failed (no text layer)

-- ---------------------------------------------------------------------------
-- 1. approve_document
-- ---------------------------------------------------------------------------
SELECT pg_temp.ok('setup: review-me is needs_review, done-one is done',
    (SELECT status FROM cv_documents WHERE id = pg_temp.doc('review-me')) = 'needs_review'
    AND (SELECT status FROM cv_documents WHERE id = pg_temp.doc('done-one')) = 'done');
SELECT pg_temp.ok('approve: needs_review → done, reviewed_at set',
    (SELECT status = 'done' AND reviewed_at IS NOT NULL FROM approve_document(pg_temp.doc('review-me'))));
SELECT pg_temp.ok('approve: the reasons are kept (what was reviewed), the candidate is untouched',
    (SELECT status_reason IS NOT NULL FROM cv_documents WHERE id = pg_temp.doc('review-me'))
    AND EXISTS (SELECT 1 FROM candidates WHERE document_id = pg_temp.doc('review-me')));
SELECT pg_temp.expect_error('approve: a done document → CV409',
    format('SELECT approve_document(%s)', pg_temp.doc('done-one')), 'CV409');
SELECT pg_temp.expect_error('approve: a failed document → CV409',
    format('SELECT approve_document(%s)', pg_temp.doc('scan')), 'CV409');
SELECT pg_temp.expect_error('approve: unknown document → CV404', 'SELECT approve_document(-1)', 'CV404');

-- ---------------------------------------------------------------------------
-- 2. delete_document
-- ---------------------------------------------------------------------------
SELECT id AS del_doc FROM cv_documents WHERE id = pg_temp.doc('delete-me') \gset
SELECT pg_temp.ok('delete: returns the file name and the status it had',
    (SELECT (file_name, status) FROM delete_document(:del_doc)) = ('delete-me.pdf'::text, 'needs_review'::text));
SELECT pg_temp.ok('delete: document, runs, candidate and children are gone',
    NOT EXISTS (SELECT 1 FROM cv_documents WHERE id = :del_doc)
    AND NOT EXISTS (SELECT 1 FROM extraction_runs WHERE document_id = :del_doc)
    AND NOT EXISTS (SELECT 1 FROM candidates WHERE document_id = :del_doc));
SELECT pg_temp.ok('delete: no tombstone, the same file can be registered again as new',
    (SELECT outcome FROM register_document('delete-me.pdf', pg_temp.sha('delete-me'), 1000, 'exec-again')) = 'new');
SELECT pg_temp.expect_success('delete: a done document can be deleted too',
    format('SELECT delete_document(%s)', pg_temp.doc('done-one')));
SELECT pg_temp.expect_error('delete: a failed document → CV409 (stays in failed/)',
    format('SELECT delete_document(%s)', pg_temp.doc('scan')), 'CV409');
SELECT pg_temp.expect_error('delete: a document being processed → CV409',
    format('SELECT delete_document(%s)', pg_temp.doc('busy')), 'CV409');
SELECT pg_temp.expect_error('delete: unknown document → CV404', 'SELECT delete_document(-1)', 'CV404');

-- ---------------------------------------------------------------------------
-- 3. Privileges: the API runs these two functions, and still writes no table
-- ---------------------------------------------------------------------------
SELECT pg_temp.ok('privileges: cv_api can execute approve_document and delete_document',
    has_function_privilege('cv_api', 'approve_document(bigint)', 'EXECUTE')
    AND has_function_privilege('cv_api', 'delete_document(bigint)', 'EXECUTE'));
SELECT pg_temp.ok('privileges: cv_ingest (n8n) cannot',
    NOT has_function_privilege('cv_ingest', 'approve_document(bigint)', 'EXECUTE')
    AND NOT has_function_privilege('cv_ingest', 'delete_document(bigint)', 'EXECUTE'));
SELECT pg_temp.ok('privileges: cv_api still has no UPDATE / DELETE on the tables',
    NOT has_table_privilege('cv_api', 'cv_documents', 'UPDATE')
    AND NOT has_table_privilege('cv_api', 'cv_documents', 'DELETE')
    AND NOT has_table_privilege('cv_api', 'candidates', 'DELETE'));
SELECT pg_temp.ok('privileges: cv_api can read reviewed_at',
    has_column_privilege('cv_api', 'cv_documents', 'reviewed_at', 'SELECT'));
SELECT pg_temp.ok('privileges: the new functions belong to cv_owner',
    (SELECT bool_and(pg_get_userbyid(proowner) = 'cv_owner') FROM pg_proc
      WHERE proname IN ('approve_document', 'delete_document')));

SELECT pg_temp.finish();
ROLLBACK;
