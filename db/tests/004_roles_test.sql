-- Tests of the roles (004_roles.sql): what each role can and cannot do. Run by scripts/check_db.sh.
-- Statements run as cv_* roles must not use pg_temp helpers: values are inlined with format().
\set ON_ERROR_STOP on
\set QUIET on
\o /dev/null

BEGIN;
\ir _helpers.sql

-- a complete candidate to read, ingested by the normal path (as superuser)
SELECT pg_temp.new_run('roles');
SELECT ingest_cv((SELECT max(id) FROM extraction_runs),
                 jsonb_set(pg_read_file('/fixtures/contract/valid/full.json')::jsonb, '{warnings}', '[]'));

CREATE TEMP TABLE ctx ON COMMIT DROP AS
SELECT pg_temp.doc('roles') AS doc_id,
       jsonb_set(pg_read_file('/fixtures/contract/valid/full.json')::jsonb, '{warnings}', '[]')::text AS payload;

-- ---------------------------------------------------------------------------
-- 1. Ownership
-- ---------------------------------------------------------------------------
SELECT pg_temp.ok('owner: every table/view of public belongs to cv_owner',
    NOT EXISTS (SELECT 1 FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace
                WHERE n.nspname = 'public' AND c.relkind IN ('r', 'v')
                  AND pg_get_userbyid(c.relowner) <> 'cv_owner'));
SELECT pg_temp.ok('owner: every function of public belongs to cv_owner',
    NOT EXISTS (SELECT 1 FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
                WHERE n.nspname = 'public' AND pg_get_userbyid(p.proowner) <> 'cv_owner'));
SELECT pg_temp.ok('owner: SECURITY DEFINER functions pin a search_path with pg_temp last',
    NOT EXISTS (SELECT 1 FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
                WHERE n.nspname = 'public' AND p.prosecdef
                  AND NOT coalesce(array_to_string(p.proconfig, ',') LIKE '%search_path=pg_catalog, public, pg_temp%', false)));

-- ---------------------------------------------------------------------------
-- 2. cv_api: read-only, no raw columns
-- ---------------------------------------------------------------------------
SELECT pg_temp.expect_success_as('cv_api', 'read candidates and children',
    $q$SELECT c.first_name, e.company, s.normalized_name
       FROM candidates c JOIN experiences e ON e.candidate_id = c.id
       JOIN candidate_skills cs ON cs.candidate_id = c.id JOIN skills s ON s.id = cs.skill_id$q$);
SELECT pg_temp.expect_success_as('cv_api', 'read v_candidates (age, seniority functions)',
    $q$SELECT age, years_of_experience, years_of_experience_incl_internships FROM v_candidates$q$);
SELECT pg_temp.expect_success_as('cv_api', 'read document status columns',
    $q$SELECT id, file_name, status, status_reason FROM cv_documents$q$);
SELECT pg_temp.expect_error_as('cv_api', 'read cv_documents.raw_text',
    $q$SELECT raw_text FROM cv_documents$q$, '42501');
SELECT pg_temp.expect_error_as('cv_api', 'SELECT * on cv_documents (includes raw_text)',
    $q$SELECT * FROM cv_documents$q$, '42501');
SELECT pg_temp.expect_error_as('cv_api', 'read extraction_runs.raw_llm_output',
    $q$SELECT raw_llm_output FROM extraction_runs$q$, '42501');
SELECT pg_temp.expect_error_as('cv_api', 'read v_retention_due (admin view)',
    $q$SELECT * FROM v_retention_due$q$, '42501');
SELECT pg_temp.expect_error_as('cv_api', 'UPDATE a candidate',
    $q$UPDATE candidates SET first_name = 'x'$q$, '42501');
SELECT pg_temp.expect_error_as('cv_api', 'INSERT a skill',
    $q$INSERT INTO skills (normalized_name) VALUES ('zz')$q$, '42501');
SELECT pg_temp.expect_error_as('cv_api', 'call register_document',
    $q$SELECT register_document('x.pdf', repeat('c', 64), 1, 'e')$q$, '42501');
SELECT pg_temp.expect_error_as('cv_api', 'call purge_candidate',
    format('SELECT purge_candidate(%s)', (SELECT doc_id FROM ctx)), '42501');

-- ---------------------------------------------------------------------------
-- 3. cv_ingest: the pipeline API, nothing else
-- ---------------------------------------------------------------------------
SELECT pg_temp.expect_success_as('cv_ingest', 'full pipeline: register → start → ingest',
    format($q$SELECT ingest_cv(
                (SELECT run_id FROM start_extraction(
                    (SELECT document_id FROM register_document('ingest.pdf', repeat('d', 64), 1000, 'exec-ingest')),
                    repeat('texte de CV ', 50), 'test', 'fake-model', 'extract_cv.v1', '1.1.0', 'exec-ingest')),
                %L::jsonb)$q$, (SELECT payload FROM ctx)));
SELECT pg_temp.ok('cv_ingest: the pipeline really wrote the candidate (as cv_owner)',
    (SELECT d.status = 'done' AND EXISTS (SELECT 1 FROM candidates c WHERE c.document_id = d.id)
       FROM cv_documents d WHERE d.file_sha256 = repeat('d', 64)));
SELECT pg_temp.expect_success_as('cv_ingest', 'mark_failed',
    $q$SELECT mark_failed('exec-unknown', 'boom')$q$);
SELECT pg_temp.expect_error_as('cv_ingest', 'read candidates',
    $q$SELECT * FROM candidates$q$, '42501');
SELECT pg_temp.expect_error_as('cv_ingest', 'INSERT a candidate directly',
    format($q$INSERT INTO candidates (document_id, extraction_run_id) VALUES (%s, 1)$q$, (SELECT doc_id FROM ctx)),
    '42501');
SELECT pg_temp.expect_error_as('cv_ingest', 'UPDATE a document status directly',
    $q$UPDATE cv_documents SET status = 'done'$q$, '42501');
SELECT pg_temp.expect_error_as('cv_ingest', 'DELETE a document',
    $q$DELETE FROM cv_documents$q$, '42501');
SELECT pg_temp.expect_error_as('cv_ingest', 'call an internal helper (resolve_skill)',
    $q$SELECT resolve_skill('Rust', 'programming_language')$q$, '42501');
SELECT pg_temp.expect_error_as('cv_ingest', 'call purge_candidate',
    format('SELECT purge_candidate(%s)', (SELECT doc_id FROM ctx)), '42501');

-- ---------------------------------------------------------------------------
-- 4. Any other role (PUBLIC) gets nothing; cv_owner can purge
-- ---------------------------------------------------------------------------
CREATE ROLE cv_test_nobody NOLOGIN;  -- rolled back with the test transaction
SELECT pg_temp.expect_error_as('cv_test_nobody', 'read candidates',
    $q$SELECT 1 FROM public.candidates$q$, '42501');  -- unqualified: 42P01, the schema is not even visible
SELECT pg_temp.expect_error_as('cv_test_nobody', 'call register_document',
    $q$SELECT public.register_document('x.pdf', repeat('e', 64), 1, 'e')$q$, '42501');
SELECT pg_temp.expect_success_as('cv_owner', 'purge_candidate',
    format('SELECT purge_candidate(%s)', (SELECT doc_id FROM ctx)));

SELECT pg_temp.finish();
ROLLBACK;
