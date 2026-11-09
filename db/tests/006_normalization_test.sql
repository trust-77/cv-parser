-- Tests of 006_text_normalization.sql (single-line texts, URLs, replay) and 007_skill_catalogue.sql.
\set ON_ERROR_STOP on
\set QUIET on
\o /dev/null

BEGIN;
\ir _helpers.sql

CREATE TEMP TABLE fx AS
SELECT jsonb_set(pg_read_file('/fixtures/contract/valid/full.json')::jsonb, '{warnings}', '[]') AS payload;
-- text literal → JSON string (to_jsonb() cannot type a bare literal)
CREATE FUNCTION pg_temp.j(t text) RETURNS jsonb LANGUAGE sql IMMUTABLE AS $$ SELECT to_jsonb(t) $$;

-- ---------------------------------------------------------------------------
-- 1. ingest_text: the line breaks of the PDF layout are not data
-- ---------------------------------------------------------------------------
SELECT pg_temp.ok('text: line break inside a sentence → one space',
    ingest_text(pg_temp.j(E'Data analyst avec 4 ans\nd''expérience'), 'x') = 'Data analyst avec 4 ans d''expérience');
SELECT pg_temp.ok('text: CRLF, tabs, repeated and non-breaking spaces → one space',
    ingest_text(pg_temp.j(E'Mars 2019 –\r\n\tDécembre  2021'), 'x') = E'Mars 2019 – Décembre 2021');
SELECT pg_temp.ok('text: word cut by a hyphen at the end of a line → glued, hyphen kept',
    ingest_text(pg_temp.j(E'Université de Antanana-\nrivo'), 'x') = 'Université de Antanana-rivo');
SELECT pg_temp.ok('text: a dash between spaces is not a cut word ("Août –⏎2018")',
    ingest_text(pg_temp.j(E'Juin 2018 – Août -\n2018'), 'x') = E'Juin 2018 – Août - 2018');
SELECT pg_temp.ok('text: leading/trailing line breaks trimmed, blank → NULL',
    ingest_text(pg_temp.j(E'\n  Python \n'), 'x') = 'Python' AND ingest_text(pg_temp.j(E' \n\t '), 'x') IS NULL);
SELECT pg_temp.ok('text: numbers and booleans still accepted as text',
    ingest_text('2021'::jsonb, 'x') = '2021' AND ingest_text('true'::jsonb, 'x') = 'true');
SELECT pg_temp.expect_error('text: an object is still a structural error',
    $q$SELECT ingest_text('{"a": 1}'::jsonb, 'x')$q$, 'CV001');

-- ---------------------------------------------------------------------------
-- 2. ingest_url: a URL never contains whitespace
-- ---------------------------------------------------------------------------
SELECT pg_temp.ok('url: split after a hyphen → joined',
    ingest_url(pg_temp.j(E'linkedin.com/in/patrick-delmas-\nexemple'), 'x') = 'linkedin.com/in/patrick-delmas-exemple');
SELECT pg_temp.ok('url: split after a slash → joined without space',
    ingest_url(pg_temp.j(E'github.com/\nelodie'), 'x') = 'github.com/elodie');
SELECT pg_temp.ok('url: null / blank → NULL',
    ingest_url('null'::jsonb, 'x') IS NULL AND ingest_url(pg_temp.j(E' \n '), 'x') IS NULL);

-- ---------------------------------------------------------------------------
-- 3. ingest_cv applies both rules to the stored rows
-- ---------------------------------------------------------------------------
SELECT ingest_cv(pg_temp.new_run('broken-lines'),
    jsonb_set(jsonb_set(jsonb_set(jsonb_set((SELECT payload FROM fx),
        '{candidate,linkedin_url}', pg_temp.j(E'linkedin.com/in/jean-\nexemple')),
        '{candidate,summary}', pg_temp.j(E'Développeur web\navec 5 ans d''expérience.')),
        '{experiences,0,period_raw}', pg_temp.j(E'Mars 2019 –\nDécembre 2021')),
        '{projects,0,url}', pg_temp.j(E'github.com/jean/\nprojet'))) \gset ignore_
SELECT pg_temp.ok('ingest_cv: linkedin_url joined, summary on one line',
    (SELECT linkedin_url = 'linkedin.com/in/jean-exemple' AND summary = 'Développeur web avec 5 ans d''expérience.'
       FROM candidates WHERE document_id = pg_temp.doc('broken-lines')));
SELECT pg_temp.ok('ingest_cv: period_raw of an experience on one line',
    (SELECT e.period_raw = E'Mars 2019 – Décembre 2021'
       FROM experiences e JOIN candidates c ON c.id = e.candidate_id
      WHERE c.document_id = pg_temp.doc('broken-lines') AND e.sort_order = 0));
SELECT pg_temp.ok('ingest_cv: project url joined',
    (SELECT p.url = 'github.com/jean/projet'
       FROM projects p JOIN candidates c ON c.id = p.candidate_id
      WHERE c.document_id = pg_temp.doc('broken-lines') AND p.sort_order = 0));
SELECT pg_temp.ok('ingest_cv: no stored text value of this candidate contains a line break',
    NOT EXISTS (
        SELECT 1 FROM candidates c, jsonb_each_text(to_jsonb(c)) e(k, v)
         WHERE c.document_id = pg_temp.doc('broken-lines') AND v ~ '\n'
        UNION ALL
        SELECT 1 FROM candidates c JOIN experiences x ON x.candidate_id = c.id, jsonb_each_text(to_jsonb(x)) e(k, v)
         WHERE c.document_id = pg_temp.doc('broken-lines') AND v ~ '\n'));
SELECT pg_temp.ok('ingest_cv: the raw LLM output is kept untouched (line breaks included)',
    (SELECT raw_llm_output #>> '{candidate,linkedin_url}' = E'linkedin.com/in/jean-\nexemple'
       FROM extraction_runs WHERE document_id = pg_temp.doc('broken-lines')));

-- ---------------------------------------------------------------------------
-- 4. replay_extraction: re-ingestion of the stored output, no LLM call
-- ---------------------------------------------------------------------------
-- the stored output contains a skill that the catalogue now knows under an alias
SELECT id AS replay_src FROM extraction_runs WHERE document_id = pg_temp.doc('broken-lines') \gset
UPDATE extraction_runs
   SET raw_llm_output = jsonb_set(raw_llm_output, '{skills}',
                                  '[{"name": "Microsoft Excel", "category": "other"}]')
 WHERE id = :replay_src;
SELECT id AS old_candidate FROM candidates WHERE document_id = pg_temp.doc('broken-lines') \gset

SELECT * FROM replay_extraction(pg_temp.doc('broken-lines')) \gset replay_
SELECT pg_temp.ok('replay: returns a new run, a candidate and a final status',
    :replay_run_id > :replay_src AND :'replay_status' IN ('done', 'needs_review'));
SELECT pg_temp.ok('replay: the new run points to the LLM run, succeeded, without execution nor tokens',
    (SELECT replay_of_run_id = :replay_src AND status = 'succeeded' AND n8n_execution_id IS NULL
            AND input_tokens IS NULL AND prompt_version = 'extract_cv.v1' AND llm_model = 'fake-model'
       FROM extraction_runs WHERE id = :replay_run_id));
SELECT pg_temp.ok('replay: the candidate is rebuilt from the replay run',
    (SELECT id <> :old_candidate AND extraction_run_id = :replay_run_id
       FROM candidates WHERE document_id = pg_temp.doc('broken-lines')));
SELECT pg_temp.ok('replay: the current catalogue applies ("Microsoft Excel" → excel, curated tool)',
    (SELECT s.normalized_name = 'excel' AND s.category = 'tool' AND s.is_curated AND cs.raw_name = 'Microsoft Excel'
       FROM candidate_skills cs JOIN skills s ON s.id = cs.skill_id
       JOIN candidates c ON c.id = cs.candidate_id WHERE c.document_id = pg_temp.doc('broken-lines')));
SELECT pg_temp.ok('replay: the document is no longer processing',
    (SELECT status IN ('done', 'needs_review') FROM cv_documents WHERE id = pg_temp.doc('broken-lines')));

SELECT run_id AS replay2_run FROM replay_extraction(pg_temp.doc('broken-lines')) \gset
SELECT pg_temp.ok('replay of a replay: still points to the original LLM run',
    (SELECT replay_of_run_id = :replay_src FROM extraction_runs WHERE id = :replay2_run));

SELECT pg_temp.new_run('still-running') \gset ignore_
SELECT pg_temp.expect_error('replay: a document being processed is refused',
    format('SELECT replay_extraction(%s)', pg_temp.doc('still-running')), 'CV001');
SELECT pg_temp.expect_error('replay: an unknown document is refused',
    'SELECT replay_extraction(-1)', 'CV001');
SELECT pg_temp.expect_error('replay: a purged document is refused (no output left)',
    format('SELECT replay_extraction((SELECT document_id FROM purge_candidate(%s)))', pg_temp.doc('broken-lines')),
    'CV001');
SELECT pg_temp.expect_error('constraint: a replay run cannot carry an n8n execution id',
    format('UPDATE extraction_runs SET n8n_execution_id = %L WHERE id = %s', 'exec-x', :replay_run_id), '23514');

-- ---------------------------------------------------------------------------
-- 5. Privileges: replay is an admin tool
-- ---------------------------------------------------------------------------
SELECT pg_temp.ok('privileges: neither n8n nor the API can replay',
    NOT has_function_privilege('cv_ingest', 'replay_extraction(bigint)', 'EXECUTE')
    AND NOT has_function_privilege('cv_api', 'replay_extraction(bigint)', 'EXECUTE'));
SELECT pg_temp.ok('privileges: the API can read replay_of_run_id',
    has_column_privilege('cv_api', 'extraction_runs', 'replay_of_run_id', 'SELECT'));
SELECT pg_temp.ok('privileges: cv_ingest can still execute ingest_cv (CREATE OR REPLACE kept the grant)',
    has_function_privilege('cv_ingest', 'ingest_cv(bigint, jsonb, jsonb)', 'EXECUTE'));
SELECT pg_temp.ok('privileges: the new functions belong to cv_owner',
    (SELECT bool_and(pg_get_userbyid(proowner) = 'cv_owner') FROM pg_proc
      WHERE proname IN ('ingest_url', 'replay_extraction', 'ingest_text', 'ingest_cv')));

-- ---------------------------------------------------------------------------
-- 6. Skill catalogue (007)
-- ---------------------------------------------------------------------------
SELECT pg_temp.ok('catalogue: skills of the test set are curated with their category',
    (SELECT count(*) = 4 FROM skills WHERE is_curated AND (normalized_name, category) IN
        (('flutter', 'framework'), ('power bi', 'tool'), ('design system', 'methodology'), ('rigueur', 'soft_skill'))));
SELECT pg_temp.ok('catalogue: aliases resolve to the curated skill',
    (SELECT s.normalized_name FROM skills s WHERE s.id = resolve_skill('Adobe Photoshop', 'other')) = 'photoshop'
    AND (SELECT s.normalized_name FROM skills s WHERE s.id = resolve_skill('PowerBI', 'other')) = 'power bi');
SELECT pg_temp.ok('catalogue: a curated category wins over the LLM category',
    (SELECT s.category FROM skills s WHERE s.id = resolve_skill('Prototypage', 'other')) = 'methodology');

SELECT pg_temp.finish();
ROLLBACK;
