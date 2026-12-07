-- Tests of the ingestion API (003_ingest.sql). Run by scripts/check_db.sh.
-- Payloads come from the real contract fixtures (tests/fixtures mounted on /fixtures).
\set ON_ERROR_STOP on
\set QUIET on
\o /dev/null

BEGIN;
\ir _helpers.sql

CREATE TEMP TABLE fx ON COMMIT DROP AS
SELECT pg_read_file('/fixtures/contract/valid/full.json')::jsonb AS payload;

-- full.json without the LLM warning → should be ingested as 'done'
CREATE FUNCTION pg_temp.clean_payload()
RETURNS jsonb LANGUAGE sql STABLE AS $$
    SELECT jsonb_set(payload, '{warnings}', '[]') FROM fx
$$;

-- results of ingest_cv calls, by label
CREATE TEMP TABLE res (label text PRIMARY KEY, candidate_id bigint, status text, reasons text[]) ON COMMIT DROP;

-- ---------------------------------------------------------------------------
-- 1. parse_partial_date
-- ---------------------------------------------------------------------------
SELECT pg_temp.ok('parse: 2020 → year',
    (SELECT (parsed_date, parsed_precision)::text FROM parse_partial_date('2020')) = '(2020-01-01,year)');
SELECT pg_temp.ok('parse: 2020-03 → month',
    (SELECT (parsed_date, parsed_precision)::text FROM parse_partial_date('2020-03')) = '(2020-03-01,month)');
SELECT pg_temp.ok('parse: 2020-02-29 → day (leap year)',
    (SELECT (parsed_date, parsed_precision)::text FROM parse_partial_date('2020-02-29')) = '(2020-02-29,day)');
SELECT pg_temp.ok('parse: 2020-02-30 → NULL',
    (SELECT parsed_date IS NULL AND parsed_precision IS NULL FROM parse_partial_date('2020-02-30')));
SELECT pg_temp.ok('parse: 2021-02-29 → NULL (not a leap year)',
    (SELECT parsed_date IS NULL FROM parse_partial_date('2021-02-29')));
SELECT pg_temp.ok('parse: 2020-13 → NULL', (SELECT parsed_date IS NULL FROM parse_partial_date('2020-13')));
SELECT pg_temp.ok('parse: 0202 → NULL (year out of range)', (SELECT parsed_date IS NULL FROM parse_partial_date('0202')));
SELECT pg_temp.ok('parse: "mars 2020" → NULL', (SELECT parsed_date IS NULL FROM parse_partial_date('mars 2020')));
SELECT pg_temp.ok('parse: NULL → NULL', (SELECT parsed_date IS NULL FROM parse_partial_date(NULL)));

-- ---------------------------------------------------------------------------
-- 2. register_document: idempotence by hash
-- ---------------------------------------------------------------------------
SELECT pg_temp.ok('register: unknown hash → new',
    (SELECT outcome FROM register_document('a.pdf', pg_temp.sha('reg'), 10, 'exec-reg')) = 'new');
SELECT pg_temp.ok('register: same hash again → duplicate, same document',
    (SELECT (document_id, outcome) FROM register_document('a-copy.pdf', pg_temp.sha('reg'), 10, 'exec-reg-2'))
        = (pg_temp.doc('reg'), 'duplicate'::text));
SELECT pg_temp.ok('register: same hash twice → one single document',
    (SELECT count(*) FROM cv_documents WHERE file_sha256 = pg_temp.sha('reg')) = 1);
SELECT pg_temp.ok('register: new document is processing, with execution id',
    (SELECT status = 'processing' AND last_execution_id = 'exec-reg' FROM cv_documents WHERE id = pg_temp.doc('reg')));
SELECT pg_temp.ok('register: uppercase hash is normalized (same document)',
    (SELECT outcome FROM register_document('a.pdf', upper(pg_temp.sha('reg')), 10, 'exec-reg-3')) = 'duplicate');

-- ---------------------------------------------------------------------------
-- 3. start_extraction: text quality gate
-- ---------------------------------------------------------------------------
SELECT register_document('scan.pdf', pg_temp.sha('scan'), 10, 'exec-scan');
SELECT pg_temp.ok('start_extraction: short text → no_text_layer, no run',
    (SELECT run_id IS NULL AND outcome = 'no_text_layer'
       FROM start_extraction(pg_temp.doc('scan'), '  12 ', 'test', 'm', 'p', 's', 'exec-scan')));
SELECT pg_temp.ok('start_extraction: short text → document failed with reason, text kept',
    (SELECT status = 'failed' AND status_reason LIKE 'no_text_layer%' AND raw_text = '  12 '
       FROM cv_documents WHERE id = pg_temp.doc('scan')));
SELECT pg_temp.expect_error('start_extraction on a document not processing',
    $q$SELECT start_extraction(pg_temp.doc('scan'), repeat('x', 300), 'test', 'm', 'p', 's', 'e')$q$, 'CV001');

-- ---------------------------------------------------------------------------
-- 4. Complete success → done
-- ---------------------------------------------------------------------------
SELECT pg_temp.new_run('ok');
INSERT INTO res
SELECT 'ok', * FROM ingest_cv((SELECT max(id) FROM extraction_runs WHERE document_id = pg_temp.doc('ok')),
                              pg_temp.clean_payload(), '{"input_tokens": 1200, "output_tokens": 800}');

SELECT pg_temp.ok('success: status done, no reason',
    (SELECT status = 'done' AND reasons = '{}' FROM res WHERE label = 'ok'),
    (SELECT array_to_string(reasons, ' | ') FROM res WHERE label = 'ok'));
SELECT pg_temp.ok('success: document done, no status_reason',
    (SELECT status = 'done' AND status_reason IS NULL FROM cv_documents WHERE id = pg_temp.doc('ok')));
SELECT pg_temp.ok('success: run succeeded with raw output and metrics',
    (SELECT status = 'succeeded' AND finished_at IS NOT NULL AND raw_llm_output = pg_temp.clean_payload()
            AND input_tokens = 1200
       FROM extraction_runs WHERE document_id = pg_temp.doc('ok')));
SELECT pg_temp.ok('success: all sections inserted (2 edu, 3 exp, 3 languages, 1 cert, 1 project, 2 interests)',
    (SELECT (SELECT count(*) FROM educations e WHERE e.candidate_id = c.id) = 2
        AND (SELECT count(*) FROM experiences e WHERE e.candidate_id = c.id) = 3
        AND (SELECT count(*) FROM candidate_languages l WHERE l.candidate_id = c.id) = 3
        AND (SELECT count(*) FROM certifications x WHERE x.candidate_id = c.id) = 1
        AND (SELECT count(*) FROM projects p WHERE p.candidate_id = c.id) = 1
        AND cardinality(c.interests) = 2
       FROM candidates c WHERE c.id = (SELECT candidate_id FROM res WHERE label = 'ok')));
SELECT pg_temp.ok('success: alias resolved (JS → curated javascript)',
    EXISTS (SELECT 1 FROM candidate_skills cs JOIN skills s ON s.id = cs.skill_id
            WHERE cs.candidate_id = (SELECT candidate_id FROM res WHERE label = 'ok')
              AND cs.raw_name = 'JS' AND s.normalized_name = 'javascript' AND s.is_curated));
SELECT pg_temp.ok('success: unknown skill created, not curated',
    (SELECT NOT is_curated AND category = 'soft_skill' FROM skills WHERE normalized_name = 'travail en équipe'));
SELECT pg_temp.ok('success: "Juin 2023 – 2023" stored as month → year',
    (SELECT start_date = '2023-06-01' AND start_date_precision = 'month'
            AND end_date = '2023-01-01' AND end_date_precision = 'year'
            AND employment_type = 'apprenticeship' AND period_raw = 'Juin 2023 – 2023'
       FROM experiences WHERE company = 'Alternance Exemple'));
SELECT pg_temp.ok('success: ongoing education keeps its planned end date',
    (SELECT is_current AND end_date = '2024-01-01' FROM educations
      WHERE candidate_id = (SELECT candidate_id FROM res WHERE label = 'ok') AND degree = 'Master'));
SELECT pg_temp.ok('success: country_code stored',
    (SELECT country_code = 'MG' FROM candidates WHERE id = (SELECT candidate_id FROM res WHERE label = 'ok')));
SELECT pg_temp.expect_error('ingest_cv twice on the same run (already succeeded)',
    $q$SELECT ingest_cv((SELECT max(id) FROM extraction_runs WHERE document_id = pg_temp.doc('ok')),
                        pg_temp.clean_payload())$q$, 'CV001');

-- ---------------------------------------------------------------------------
-- 5. LLM warnings → needs_review
-- ---------------------------------------------------------------------------
SELECT pg_temp.new_run('warn');
INSERT INTO res
SELECT 'warn', * FROM ingest_cv((SELECT max(id) FROM extraction_runs WHERE document_id = pg_temp.doc('warn')),
                                (SELECT payload FROM fx));
SELECT pg_temp.ok('llm warning: needs_review with "llm:" reason',
    (SELECT status = 'needs_review' AND reasons = ARRAY['llm: ' || ((SELECT payload FROM fx) -> 'warnings' ->> 0)]
       FROM res WHERE label = 'warn'),
    (SELECT array_to_string(reasons, ' | ') FROM res WHERE label = 'warn'));

-- ---------------------------------------------------------------------------
-- 6. Invalid optional values → NULL + reason, ingestion still succeeds → needs_review
-- ---------------------------------------------------------------------------
SELECT pg_temp.new_run('invalid');
INSERT INTO res
SELECT 'invalid', * FROM ingest_cv(
    (SELECT max(id) FROM extraction_runs WHERE document_id = pg_temp.doc('invalid')),
    (SELECT p
       FROM (SELECT pg_temp.clean_payload() AS p0) s,
            LATERAL (SELECT
                jsonb_set(jsonb_set(jsonb_set(jsonb_set(jsonb_set(jsonb_set(p0,
                    '{candidate,email}', '"not-an-email"'),
                    '{candidate,birth_date}', '"2020-02-30"'),
                    '{candidate,location,country_code}', '"MDG"'),
                    '{candidate,profile_category}', '"web"'),
                    '{experiences,1,end_date}', '"2021"'),          -- before its start (2022-06)
                    '{languages,1,level}', '"fluent"') AS p) x));

SELECT pg_temp.ok('invalid fields: needs_review with one reason per field (6)',
    (SELECT status = 'needs_review' AND cardinality(reasons) = 6 FROM res WHERE label = 'invalid'),
    (SELECT array_to_string(reasons, ' | ') FROM res WHERE label = 'invalid'));
SELECT pg_temp.ok('invalid fields: invalid values stored as NULL, valid ones kept',
    (SELECT email IS NULL AND birth_date IS NULL AND country_code IS NULL AND profile_category IS NULL
            AND first_name = 'Hery' AND phone IS NOT NULL
       FROM candidates WHERE id = (SELECT candidate_id FROM res WHERE label = 'invalid')));
SELECT pg_temp.ok('invalid fields: inconsistent end_date dropped, start kept',
    (SELECT end_date IS NULL AND start_date = '2022-06-01' FROM experiences
      WHERE candidate_id = (SELECT candidate_id FROM res WHERE label = 'invalid') AND sort_order = 1));
SELECT pg_temp.ok('invalid fields: reasons copied to cv_documents.status_reason',
    (SELECT status = 'needs_review' AND status_reason LIKE '%candidate.email%'
       FROM cv_documents WHERE id = pg_temp.doc('invalid')));

-- ---------------------------------------------------------------------------
-- 7. Reprocessing replaces the candidate
-- ---------------------------------------------------------------------------
UPDATE cv_documents SET status = 'processing', last_execution_id = 'exec-ok-v2' WHERE id = pg_temp.doc('ok');
SELECT start_extraction(pg_temp.doc('ok'), repeat('texte de CV ', 50), 'test', 'fake-model-v2', 'extract_cv.v2',
                        '1.1.0', 'exec-ok-v2');
INSERT INTO res
SELECT 'ok-v2', * FROM ingest_cv(
    (SELECT max(id) FROM extraction_runs WHERE document_id = pg_temp.doc('ok')),
    jsonb_set(jsonb_set(pg_temp.clean_payload(), '{candidate,first_name}', '"Rado"'),
              '{experiences}', pg_temp.clean_payload() -> 'experiences' -> 0 || '[]'::jsonb));

SELECT pg_temp.ok('reprocess: still one candidate for the document, the new one',
    (SELECT count(*) = 1 AND bool_and(first_name = 'Rado')
       FROM candidates WHERE document_id = pg_temp.doc('ok')));
SELECT pg_temp.ok('reprocess: old candidate and its children are gone',
    NOT EXISTS (SELECT 1 FROM candidates WHERE id = (SELECT candidate_id FROM res WHERE label = 'ok'))
    AND NOT EXISTS (SELECT 1 FROM experiences WHERE candidate_id = (SELECT candidate_id FROM res WHERE label = 'ok')));
SELECT pg_temp.ok('reprocess: new candidate linked to the new run, with 1 experience',
    (SELECT c.extraction_run_id = (SELECT max(id) FROM extraction_runs WHERE document_id = pg_temp.doc('ok'))
            AND (SELECT count(*) FROM experiences e WHERE e.candidate_id = c.id) = 1
       FROM candidates c WHERE c.document_id = pg_temp.doc('ok')));
SELECT pg_temp.ok('reprocess: both runs kept in history (2 succeeded)',
    (SELECT count(*) FROM extraction_runs WHERE document_id = pg_temp.doc('ok') AND status = 'succeeded') = 2);

-- ---------------------------------------------------------------------------
-- 8. Structural error → exception, complete rollback
-- ---------------------------------------------------------------------------
UPDATE cv_documents SET status = 'processing', last_execution_id = 'exec-ok-v3' WHERE id = pg_temp.doc('ok');
SELECT start_extraction(pg_temp.doc('ok'), repeat('texte de CV ', 50), 'test', 'fake-model', 'extract_cv.v3',
                        '1.1.0', 'exec-ok-v3');

-- error discovered LATE (certifications come after candidate, experiences and skills are written)
SELECT pg_temp.expect_error('structural: certification without name',
    $q$SELECT ingest_cv(
        (SELECT max(id) FROM extraction_runs WHERE document_id = pg_temp.doc('ok')),
        jsonb_set(jsonb_set(pg_temp.clean_payload(),
                  '{skills}', pg_temp.clean_payload() -> 'skills' || '[{"name": "zz-rollback-skill", "category": "tool"}]'),
                  '{certifications,0,name}', 'null'))$q$, 'CV001');
SELECT pg_temp.ok('rollback: previous candidate still there (DELETE undone)',
    (SELECT first_name = 'Rado' FROM candidates WHERE document_id = pg_temp.doc('ok')));
SELECT pg_temp.ok('rollback: skill created before the error does not exist',
    NOT EXISTS (SELECT 1 FROM skills WHERE normalized_name = 'zz-rollback-skill'));
SELECT pg_temp.ok('rollback: run still running, document still processing',
    (SELECT r.status = 'running' AND d.status = 'processing'
       FROM extraction_runs r JOIN cv_documents d ON d.id = r.document_id
      WHERE r.id = (SELECT max(id) FROM extraction_runs WHERE document_id = pg_temp.doc('ok'))));

SELECT pg_temp.expect_error('structural: experiences is not an array',
    $q$SELECT ingest_cv((SELECT max(id) FROM extraction_runs WHERE document_id = pg_temp.doc('ok')),
                        jsonb_set(pg_temp.clean_payload(), '{experiences}', '"oops"'))$q$, 'CV001');
SELECT pg_temp.expect_error('structural: missing root key',
    $q$SELECT ingest_cv((SELECT max(id) FROM extraction_runs WHERE document_id = pg_temp.doc('ok')),
                        pg_temp.clean_payload() - 'warnings')$q$, 'CV001');
SELECT pg_temp.expect_error('structural: unknown run',
    $q$SELECT ingest_cv(-1, pg_temp.clean_payload())$q$, 'CV001');

-- ---------------------------------------------------------------------------
-- 9. mark_failed, then redeposit of a failed document → retry allowed
-- ---------------------------------------------------------------------------
SELECT pg_temp.new_run('fail');
SELECT pg_temp.ok('mark_failed: finds the document by execution id',
    (SELECT document_id FROM mark_failed('exec-fail', 'LLM timeout after 3 attempts', '{"partial": true}'))
        = pg_temp.doc('fail'));
SELECT pg_temp.ok('mark_failed: document failed with reason',
    (SELECT status = 'failed' AND status_reason = 'LLM timeout after 3 attempts'
       FROM cv_documents WHERE id = pg_temp.doc('fail')));
SELECT pg_temp.ok('mark_failed: run failed, raw output kept for audit',
    (SELECT status = 'failed' AND error_message IS NOT NULL AND raw_llm_output = '{"partial": true}'
       FROM extraction_runs WHERE document_id = pg_temp.doc('fail')));
SELECT pg_temp.ok('mark_failed: unknown execution → no row, nothing changed',
    NOT EXISTS (SELECT 1 FROM mark_failed('exec-unknown', 'boom')));

SELECT pg_temp.ok('redeposit of a failed document → retry, same document',
    (SELECT (document_id, outcome) FROM register_document('fail-again.pdf', pg_temp.sha('fail'), 1000, 'exec-fail-2'))
        = (pg_temp.doc('fail'), 'retry'::text));
SELECT pg_temp.ok('retry: back to processing, reason cleared, new execution id',
    (SELECT status = 'processing' AND status_reason IS NULL AND last_execution_id = 'exec-fail-2'
            AND file_name = 'fail-again.pdf'
       FROM cv_documents WHERE id = pg_temp.doc('fail')));
SELECT start_extraction(pg_temp.doc('fail'), repeat('texte de CV ', 50), 'test', 'fake-model', 'extract_cv.v1',
                        '1.1.0', 'exec-fail-2');
SELECT pg_temp.ok('retry: the new attempt can be ingested',
    (SELECT status FROM ingest_cv((SELECT max(id) FROM extraction_runs WHERE document_id = pg_temp.doc('fail')),
                                  pg_temp.clean_payload())) = 'done');
SELECT pg_temp.ok('retry: history = 1 failed run + 1 succeeded run',
    (SELECT array_agg(status ORDER BY id) FROM extraction_runs WHERE document_id = pg_temp.doc('fail'))
        = ARRAY['failed', 'succeeded']);
SELECT pg_temp.ok('redeposit of a done document → duplicate',
    (SELECT outcome FROM register_document('x.pdf', pg_temp.sha('fail'), 1000, 'exec-fail-3')) = 'duplicate');
SELECT pg_temp.ok('mark_failed on a done document → no row (data is not touched)',
    NOT EXISTS (SELECT 1 FROM mark_failed('exec-fail-2', 'file move failed'))
    AND (SELECT status FROM cv_documents WHERE id = pg_temp.doc('fail')) = 'done');

-- ---------------------------------------------------------------------------
-- 10. Purge (right to erasure, retention): nothing personal remains, the hash blocks re-ingestion
-- ---------------------------------------------------------------------------
SELECT pg_temp.ok('purge: returns the purged document',
    (SELECT document_id FROM purge_candidate(pg_temp.doc('fail'), 'erasure request')) = pg_temp.doc('fail'));
SELECT pg_temp.ok('purge: candidate and all its rows deleted',
    NOT EXISTS (SELECT 1 FROM candidates WHERE document_id = pg_temp.doc('fail'))
    AND NOT EXISTS (SELECT 1 FROM candidate_skills cs
                    WHERE NOT EXISTS (SELECT 1 FROM candidates c WHERE c.id = cs.candidate_id)));
SELECT pg_temp.ok('purge: no text, no file name, no LLM output, no error detail left',
    (SELECT d.status = 'purged' AND d.raw_text IS NULL AND d.file_name = '[purged]'
            AND d.status_reason LIKE 'erasure request%'
            AND bool_and(r.raw_llm_output IS NULL)
            AND bool_and(r.error_message IS NULL OR r.error_message = '[purged]')
       FROM cv_documents d JOIN extraction_runs r ON r.document_id = d.id
      WHERE d.id = pg_temp.doc('fail')
      GROUP BY d.id));
SELECT pg_temp.ok('purge: the same file dropped again → purged (never re-ingested)',
    (SELECT outcome FROM register_document('again.pdf', pg_temp.sha('fail'), 1000, 'exec-fail-4')) = 'purged');
SELECT pg_temp.expect_error('purge: a purged document cannot hold text again',
    $q$UPDATE cv_documents SET raw_text = 'x' WHERE id = pg_temp.doc('fail')$q$, '23514');
SELECT pg_temp.expect_error('purge: refused while the document is processing',
    $q$SELECT purge_candidate(pg_temp.doc('ok'))$q$, 'CV001');
SELECT pg_temp.expect_error('purge: unknown document',
    $q$SELECT purge_candidate(-1)$q$, 'CV001');

UPDATE cv_documents SET received_at = now() - interval '25 months' WHERE id = pg_temp.doc('warn');
SELECT pg_temp.ok('retention: documents older than 2 years are listed, purged ones are not',
    (SELECT array_agg(document_id) FROM v_retention_due) = ARRAY[pg_temp.doc('warn')]);

SELECT pg_temp.finish();
ROLLBACK;
