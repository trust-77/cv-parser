-- Smoke test of the schema (migrations 001 + 002). Run by scripts/check_db.sh.
-- Everything happens in a transaction that is rolled back: the database stays clean.
\set ON_ERROR_STOP on
\set QUIET on

BEGIN;

-- Runs a statement and fails unless it raises the expected SQLSTATE.
CREATE FUNCTION pg_temp.expect_error(label text, stmt text, expected_state text)
RETURNS void LANGUAGE plpgsql AS $$
BEGIN
    BEGIN
        EXECUTE stmt;
    EXCEPTION WHEN OTHERS THEN
        IF SQLSTATE = expected_state THEN
            RAISE NOTICE 'OK   (rejected) %', label;
            RETURN;
        END IF;
        RAISE EXCEPTION 'FAIL % → got % (%), expected %', label, SQLSTATE, SQLERRM, expected_state;
    END;
    RAISE EXCEPTION 'FAIL % → statement was accepted, expected error %', label, expected_state;
END $$;

-- ---------------------------------------------------------------------------
-- 1. Happy path: tests/fixtures/contract/valid/full.json, as the pipeline would insert it
-- ---------------------------------------------------------------------------
INSERT INTO cv_documents (file_name, file_sha256, file_size_bytes, status, raw_text)
VALUES ('hery_rakotoarison.pdf', repeat('a', 64), 48213, 'processing', 'Hery Rakotoarison …');

INSERT INTO extraction_runs (document_id, llm_provider, llm_model, prompt_version, schema_version)
SELECT id, 'test', 'fake-model', 'extract_cv.v1', '1.0.0' FROM cv_documents WHERE file_sha256 = repeat('a', 64);

UPDATE extraction_runs
   SET status = 'succeeded', finished_at = started_at + interval '4.2 seconds',
       raw_llm_output = '{"candidate": {}}'::jsonb;

INSERT INTO candidates (document_id, extraction_run_id, first_name, last_name, headline,
                        birth_date, birth_date_precision, city, country, email, phone,
                        linkedin_url, github_url, summary, profile_category, interests)
SELECT r.document_id, r.id, 'Hery', 'Rakotoarison', 'Développeur Backend Python',
       '1998-04-12', 'day', 'Antananarivo', 'Madagascar', 'hery.rakotoarison@example.test',
       '+261 34 00 000 00', 'https://www.linkedin.com/in/hery-rakotoarison-example',
       'https://github.com/hery-example', 'Développeur backend passionné…', 'backend',
       ARRAY['Football', 'Photographie']
FROM extraction_runs r;

INSERT INTO educations (candidate_id, sort_order, degree, field_of_study, institution, city, country,
                        start_date, start_date_precision, end_date, end_date_precision, is_current)
SELECT id, 0, 'Master', 'Génie logiciel et bases de données', 'Université Fictive d''Antananarivo',
       'Antananarivo', 'Madagascar', date '2022-01-01', 'year', NULL, NULL, true FROM candidates
UNION ALL
SELECT id, 1, 'Licence', 'Informatique', 'Université Fictive d''Antananarivo',
       'Antananarivo', NULL, date '2019-01-01', 'year', date '2022-01-01', 'year', false FROM candidates;

INSERT INTO experiences (candidate_id, sort_order, job_title, company, employment_type,
                         start_date, start_date_precision, end_date, end_date_precision,
                         is_current, description, technologies)
SELECT id, 0, 'Développeur Python', 'Exemple SARL', 'full_time',
       date '2023-02-01', 'month', NULL, NULL, true, 'Conception d''API REST…',
       ARRAY['Python', 'FastAPI', 'PostgreSQL', 'Docker'] FROM candidates
UNION ALL
SELECT id, 1, 'Stagiaire développeur web', 'Démo Tech', 'internship',
       date '2022-06-01', 'month', date '2022-09-01', 'month', false, NULL,
       ARRAY['JS', 'Django'] FROM candidates;

INSERT INTO skills (normalized_name, category) VALUES
    ('python', 'programming_language'), ('javascript', 'programming_language'),
    ('fastapi', 'framework'), ('postgresql', 'database');
INSERT INTO skill_aliases (alias, skill_id)
SELECT 'js', id FROM skills WHERE normalized_name = 'javascript';

INSERT INTO candidate_skills (candidate_id, skill_id, raw_name, sort_order)
SELECT c.id, s.id, v.raw_name, v.sort_order
FROM candidates c
CROSS JOIN (VALUES ('Python', 'python', 0), ('JS', 'javascript', 1),
                   ('FastAPI', 'fastapi', 2), ('PostgreSQL', 'postgresql', 3))
           AS v(raw_name, normalized_name, sort_order)
JOIN skills s ON s.normalized_name = v.normalized_name;

INSERT INTO candidate_languages (candidate_id, sort_order, name_raw, language_code, level_raw, level)
SELECT id, 0, 'Malagasy', 'mg', 'Langue maternelle', 'native' FROM candidates
UNION ALL SELECT id, 1, 'Français', 'fr', 'Courant', 'C1' FROM candidates
UNION ALL SELECT id, 2, 'Anglais', 'en', 'TOEIC 785', NULL FROM candidates;

INSERT INTO certifications (candidate_id, sort_order, name, issuer, issued_date, issued_date_precision)
SELECT id, 0, 'PostgreSQL Associate (fictive)', 'Organisme Exemple', date '2024-03-01', 'month' FROM candidates;

INSERT INTO projects (candidate_id, sort_order, name, description, technologies, url)
SELECT id, 0, 'CV Parser', 'Pipeline n8n de structuration de CV.', ARRAY['n8n', 'PostgreSQL'],
       'https://github.com/hery-example/cv-parser' FROM candidates;

UPDATE cv_documents SET status = 'done';

DO $$
DECLARE
    v record;
BEGIN
    SELECT * INTO v FROM v_candidates;
    ASSERT v.document_status = 'done', 'document status';
    ASSERT v.age IS NOT NULL AND v.age BETWEEN 18 AND 100, 'age is computed';
    ASSERT v.years_of_experience > 0, 'ongoing experience counted';
    ASSERT (SELECT duration_ms FROM extraction_runs) = 4200, 'run duration is generated';
    RAISE NOTICE 'OK   happy path (full.json inserted, v_candidates readable)';
END $$;

-- ---------------------------------------------------------------------------
-- 2. Years of experience: overlaps merged, internships excluded, partial dates
-- ---------------------------------------------------------------------------
INSERT INTO cv_documents (file_name, file_sha256, status) VALUES ('xp.pdf', repeat('b', 64), 'processing');
INSERT INTO extraction_runs (document_id, llm_model, prompt_version, schema_version, status, finished_at)
SELECT id, 'fake-model', 'extract_cv.v1', '1.0.0', 'succeeded', now() FROM cv_documents WHERE file_name = 'xp.pdf';
INSERT INTO candidates (document_id, extraction_run_id, first_name)
SELECT document_id, id, 'Xp' FROM extraction_runs WHERE document_id = (SELECT id FROM cv_documents WHERE file_name = 'xp.pdf');
-- an earlier failed attempt on the same document (not linked to any candidate)
INSERT INTO extraction_runs (document_id, llm_model, prompt_version, schema_version, status, finished_at, error_message)
SELECT id, 'fake-model', 'extract_cv.v1', '1.0.0', 'failed', now(), 'LLM timeout' FROM cv_documents WHERE file_name = 'xp.pdf';

INSERT INTO experiences (candidate_id, sort_order, company, employment_type,
                         start_date, start_date_precision, end_date, end_date_precision)
SELECT c.id, v.*
FROM candidates c,
     (VALUES
        -- 2018-01 → 2019-12 (month precision) = [2018-01-01, 2020-01-01) = 2 years
        (0, 'A', 'full_time',  date '2018-01-01', 'month'::date_precision, date '2019-12-01', 'month'::date_precision),
        -- freelance during all of 2019, overlaps the job above → adds nothing
        (1, 'B', 'freelance',  date '2019-01-01', 'year',  date '2019-01-01', 'year'),
        -- internship → excluded
        (2, 'C', 'internship', date '2016-01-01', 'year',  date '2017-01-01', 'year')
     ) AS v(sort_order, company, employment_type, sd, sdp, ed, edp)
WHERE c.first_name = 'Xp';

DO $$
BEGIN
    ASSERT (SELECT years_of_experience FROM v_candidates WHERE first_name = 'Xp') = 2.0,
           format('expected 2.0 years, got %s',
                  (SELECT years_of_experience FROM v_candidates WHERE first_name = 'Xp'));
    RAISE NOTICE 'OK   years_of_experience = 2.0 (overlap merged, internship excluded)';
END $$;

-- ---------------------------------------------------------------------------
-- 3. Constraints must reject invalid data
-- ---------------------------------------------------------------------------
\o /dev/null
SELECT pg_temp.expect_error('same file processed twice (sha256)',
    $q$INSERT INTO cv_documents (file_name, file_sha256) VALUES ('copy.pdf', repeat('a', 64))$q$, '23505');

SELECT pg_temp.expect_error('failed without status_reason',
    $q$UPDATE cv_documents SET status = 'failed' WHERE file_name = 'xp.pdf'$q$, '23514');

SELECT pg_temp.expect_error('unknown status',
    $q$UPDATE cv_documents SET status = 'pending' WHERE file_name = 'xp.pdf'$q$, '23514');

SELECT pg_temp.expect_error('invalid sha256',
    $q$INSERT INTO cv_documents (file_name, file_sha256) VALUES ('x.pdf', 'ABC')$q$, '23514');

SELECT pg_temp.expect_error('two running runs for the same document',
    $q$INSERT INTO extraction_runs (document_id, llm_model, prompt_version, schema_version)
       SELECT id, 'm', 'p', 's' FROM cv_documents CROSS JOIN generate_series(1, 2)
       WHERE file_name = 'xp.pdf'$q$, '23505');

SELECT pg_temp.expect_error('failed run without error_message',
    $q$UPDATE extraction_runs SET status = 'failed'
       WHERE document_id = (SELECT id FROM cv_documents WHERE file_name = 'xp.pdf')$q$, '23514');

SELECT pg_temp.expect_error('profile_category outside taxonomy',
    $q$UPDATE candidates SET profile_category = 'web' WHERE first_name = 'Xp'$q$, '23503');

SELECT pg_temp.expect_error('employment_type outside taxonomy (apprenticeship)',
    $q$UPDATE experiences SET employment_type = 'apprenticeship' WHERE company = 'A'$q$, '23503');

SELECT pg_temp.expect_error('language level outside taxonomy',
    $q$UPDATE candidate_languages SET level = 'fluent' WHERE language_code = 'fr'$q$, '23503');

SELECT pg_temp.expect_error('candidate linked to a run of another document',
    $q$UPDATE candidates SET extraction_run_id =
         (SELECT r.id FROM extraction_runs r JOIN cv_documents d ON d.id = r.document_id
          WHERE d.file_name = 'xp.pdf' AND r.status = 'failed')
       WHERE first_name = 'Hery'$q$, '23503');

SELECT pg_temp.expect_error('end_date before start_date',
    $q$UPDATE experiences SET end_date = '2010-01-01' WHERE company = 'A'$q$, '23514');

SELECT pg_temp.expect_error('date without precision',
    $q$UPDATE experiences SET end_date_precision = NULL WHERE company = 'A'$q$, '23514');

SELECT pg_temp.expect_error('invalid precision value',
    $q$UPDATE experiences SET end_date_precision = 'week' WHERE company = 'A'$q$, '23514');

SELECT pg_temp.expect_error('current experience with an end_date',
    $q$UPDATE experiences SET is_current = true WHERE company = 'A'$q$, '23514');

SELECT pg_temp.expect_error('experience without job_title nor company',
    $q$UPDATE experiences SET company = NULL WHERE company = 'A'$q$, '23514');

SELECT pg_temp.expect_error('skill not normalized (uppercase)',
    $q$INSERT INTO skills (normalized_name) VALUES ('React')$q$, '23514');

SELECT pg_temp.expect_error('invalid email',
    $q$UPDATE candidates SET email = 'not-an-email' WHERE first_name = 'Xp'$q$, '23514');

SELECT pg_temp.expect_error('migration applied twice',
    $q$INSERT INTO schema_migrations (version) VALUES ('001_init')$q$, '23505');

\o

-- ---------------------------------------------------------------------------
-- 4. Right to erasure: deleting a document removes everything about the person
-- ---------------------------------------------------------------------------
DELETE FROM cv_documents WHERE file_name = 'hery_rakotoarison.pdf';

DO $$
BEGIN
    ASSERT NOT EXISTS (SELECT 1 FROM candidates WHERE first_name = 'Hery'), 'candidate deleted';
    ASSERT (SELECT count(*) FROM candidate_languages) = 0, 'languages deleted';
    ASSERT (SELECT count(*) FROM candidate_skills) = 0, 'candidate_skills deleted';
    ASSERT (SELECT count(*) FROM skills) = 4, 'skill catalogue kept (not personal data)';
    ASSERT (SELECT count(*) FROM extraction_runs) = 2, 'only the runs of xp.pdf remain';
    RAISE NOTICE 'OK   cascade delete (document → runs, candidate, children)';
END $$;

ROLLBACK;

\echo 'All schema tests passed.'
