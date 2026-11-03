-- Tests of the schema (tables, constraints, views). Run by scripts/check_db.sh.
-- Everything happens in a transaction that is rolled back: the database stays clean.
\set ON_ERROR_STOP on
\set QUIET on
\o /dev/null

BEGIN;
\ir _helpers.sql

-- ---------------------------------------------------------------------------
-- 1. Happy path: tests/fixtures/contract/valid/full.json, inserted by hand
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
    ('test-python', 'programming_language'), ('test-javascript', 'programming_language');
INSERT INTO skill_aliases (alias, skill_id)
SELECT 'test-js', id FROM skills WHERE normalized_name = 'test-javascript';

INSERT INTO candidate_skills (candidate_id, skill_id, raw_name, sort_order)
SELECT c.id, s.id, v.raw_name, v.sort_order
FROM candidates c
CROSS JOIN (VALUES ('Python', 'test-python', 0), ('JS', 'test-javascript', 1))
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

SELECT pg_temp.ok('happy path: document status visible in v_candidates',
                  (SELECT document_status FROM v_candidates WHERE first_name = 'Hery') = 'done');
SELECT pg_temp.ok('happy path: age is computed',
                  (SELECT age FROM v_candidates WHERE first_name = 'Hery') BETWEEN 18 AND 100);
SELECT pg_temp.ok('happy path: ongoing experience counted',
                  (SELECT years_of_experience FROM v_candidates WHERE first_name = 'Hery') > 0);
SELECT pg_temp.ok('happy path: run duration is generated',
                  (SELECT duration_ms FROM extraction_runs) = 4200);

-- ---------------------------------------------------------------------------
-- 2. Years of experience: overlaps merged, internships excluded, partial dates
-- ---------------------------------------------------------------------------
SELECT pg_temp.new_candidate('xp');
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
WHERE c.first_name = 'xp';

SELECT pg_temp.ok('years_of_experience = 2.0 (overlap merged, internship excluded)',
                  (SELECT years_of_experience FROM v_candidates WHERE first_name = 'xp') = 2.0,
                  (SELECT years_of_experience::text FROM v_candidates WHERE first_name = 'xp'));

-- an earlier failed attempt on the same document (not linked to any candidate)
INSERT INTO extraction_runs (document_id, llm_model, prompt_version, schema_version, status, finished_at, error_message)
SELECT document_id, 'fake-model', 'extract_cv.v1', '1.0.0', 'failed', now(), 'LLM timeout'
FROM candidates WHERE first_name = 'xp';

-- ---------------------------------------------------------------------------
-- 3. Constraints must reject invalid data
-- ---------------------------------------------------------------------------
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
    $q$UPDATE candidates SET profile_category = 'web' WHERE first_name = 'xp'$q$, '23503');
SELECT pg_temp.expect_error('employment_type outside taxonomy',
    $q$UPDATE experiences SET employment_type = 'cdi' WHERE company = 'A'$q$, '23503');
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
    $q$UPDATE candidates SET email = 'not-an-email' WHERE first_name = 'xp'$q$, '23514');
SELECT pg_temp.expect_error('migration applied twice',
    $q$INSERT INTO schema_migrations (version) VALUES ('001_init')$q$, '23505');

-- ---------------------------------------------------------------------------
-- 4. Regressions found in the step 2 review (step 2b)
-- ---------------------------------------------------------------------------

-- a) a month-precision start followed by a year-precision end in the same year is valid:
--    "Juin 2023 – 2023" = [2023-06-01, 2024-01-01)
SELECT pg_temp.new_candidate('bug-a');
SELECT pg_temp.expect_success('bug a: experience 2023-06 (month) → 2023 (year)',
    $q$INSERT INTO experiences (candidate_id, sort_order, company, start_date, start_date_precision,
                                end_date, end_date_precision)
       SELECT id, 0, 'Stage', '2023-06-01', 'month', '2023-01-01', 'year'
       FROM candidates WHERE first_name = 'bug-a'$q$);
SELECT pg_temp.expect_success('bug a: education 2023-06 (month) → 2023 (year)',
    $q$INSERT INTO educations (candidate_id, sort_order, degree, start_date, start_date_precision,
                               end_date, end_date_precision)
       SELECT id, 0, 'Formation courte', '2023-06-01', 'month', '2023-01-01', 'year'
       FROM candidates WHERE first_name = 'bug-a'$q$);
SELECT pg_temp.expect_error('bug a: end period entirely before start is still rejected',
    $q$INSERT INTO experiences (candidate_id, sort_order, company, start_date, start_date_precision,
                                end_date, end_date_precision)
       SELECT id, 1, 'X', '2023-06-01', 'month', '2022-01-01', 'year'
       FROM candidates WHERE first_name = 'bug-a'$q$, '23514');

-- b) a finished experience whose end is in the future must not count the future
SELECT pg_temp.new_candidate('bug-b');
INSERT INTO experiences (candidate_id, sort_order, company, employment_type,
                         start_date, start_date_precision, end_date, end_date_precision)
SELECT id, 0, 'Future SA', 'full_time', date '2025-01-01', 'month', date '2027-12-01', 'month'
FROM candidates WHERE first_name = 'bug-b';
SELECT pg_temp.ok('bug b: future part of an experience is not counted',
    (SELECT years_of_experience FROM v_candidates WHERE first_name = 'bug-b')
        = round((current_date - date '2025-01-01') / 365.25, 1),
    (SELECT years_of_experience::text FROM v_candidates WHERE first_name = 'bug-b'));

-- c) an ongoing education may have a planned end date
SELECT pg_temp.new_candidate('bug-c');
SELECT pg_temp.expect_success('bug c: ongoing education with planned end date',
    $q$INSERT INTO educations (candidate_id, sort_order, degree, start_date, start_date_precision,
                               end_date, end_date_precision, is_current)
       SELECT id, 0, 'Master', '2025-01-01', 'year', '2027-01-01', 'year', true
       FROM candidates WHERE first_name = 'bug-c'$q$);

-- d) the error workflow finds a document by n8n execution id, even before any run exists
SELECT pg_temp.ok('bug d: cv_documents.last_execution_id exists',
    EXISTS (SELECT 1 FROM information_schema.columns
            WHERE table_name = 'cv_documents' AND column_name = 'last_execution_id'));
SELECT pg_temp.ok('bug d: cv_documents.last_execution_id is indexed',
    EXISTS (SELECT 1 FROM pg_indexes
            WHERE tablename = 'cv_documents' AND indexdef LIKE '%(last_execution_id)%'));
SELECT pg_temp.ok('bug d: extraction_runs.n8n_execution_id is indexed',
    EXISTS (SELECT 1 FROM pg_indexes
            WHERE tablename = 'extraction_runs' AND indexdef LIKE '%(n8n_execution_id)%'));

-- ---------------------------------------------------------------------------
-- 5. Taxonomies and raw values (step 2b)
-- ---------------------------------------------------------------------------
SELECT pg_temp.expect_success('apprenticeship is a valid employment_type',
    $q$UPDATE experiences SET employment_type = 'apprenticeship', employment_type_raw = 'Alternance',
                              period_raw = 'Juin 2023 – 2023'
       WHERE company = 'Stage'$q$);
SELECT pg_temp.expect_success('country_code ISO 3166-1 alpha-2',
    $q$UPDATE candidates SET country = 'Madagascar', country_code = 'MG' WHERE first_name = 'xp'$q$);
SELECT pg_temp.expect_error('country_code lowercase',
    $q$UPDATE candidates SET country_code = 'mg' WHERE first_name = 'xp'$q$, '23514');
SELECT pg_temp.expect_error('country_code alpha-3',
    $q$UPDATE experiences SET country_code = 'MDG' WHERE company = 'A'$q$, '23514');
SELECT pg_temp.ok('skills created without review are not curated',
    (SELECT bool_and(NOT is_curated) FROM skills WHERE normalized_name LIKE 'test-%'));

-- ---------------------------------------------------------------------------
-- 6. Seniority rules (ADR-013)
-- ---------------------------------------------------------------------------
-- 'xp': full_time [2018-01, 2020-01) + freelance inside it + internship [2016-01, 2018-01) (contiguous)
SELECT pg_temp.ok('seniority: internships included in the second indicator (2.0 + 2.0)',
    (SELECT years_of_experience_incl_internships FROM v_candidates WHERE first_name = 'xp') = 4.0,
    (SELECT years_of_experience_incl_internships::text FROM v_candidates WHERE first_name = 'xp'));

SELECT pg_temp.new_candidate('only-internship');
INSERT INTO experiences (candidate_id, sort_order, company, employment_type,
                         start_date, start_date_precision, end_date, end_date_precision)
SELECT id, 0, 'Stage SA', 'internship', date '2022-06-01', 'month', date '2022-08-01', 'month'
FROM candidates WHERE first_name = 'only-internship';
SELECT pg_temp.ok('seniority: only internships → 0 professional years (not NULL)',
    (SELECT years_of_experience FROM v_candidates WHERE first_name = 'only-internship') = 0);
SELECT pg_temp.ok('seniority: only internships → incl_internships = 0.3 (Jun–Aug = 92 days)',
    (SELECT years_of_experience_incl_internships FROM v_candidates WHERE first_name = 'only-internship') = 0.3,
    (SELECT years_of_experience_incl_internships::text FROM v_candidates WHERE first_name = 'only-internship'));

SELECT pg_temp.new_candidate('apprentice');
INSERT INTO experiences (candidate_id, sort_order, company, employment_type,
                         start_date, start_date_precision, end_date, end_date_precision)
SELECT id, 0, 'Alternance SA', 'apprenticeship', date '2020-01-01', 'month', date '2020-12-01', 'month'
FROM candidates WHERE first_name = 'apprentice';
SELECT pg_temp.ok('seniority: apprenticeship counts as professional experience (1.0)',
    (SELECT years_of_experience FROM v_candidates WHERE first_name = 'apprentice') = 1.0,
    (SELECT years_of_experience::text FROM v_candidates WHERE first_name = 'apprentice'));

SELECT pg_temp.new_candidate('no-xp');
SELECT pg_temp.ok('seniority: no experience → both NULL',
    (SELECT years_of_experience IS NULL AND years_of_experience_incl_internships IS NULL
       FROM v_candidates WHERE first_name = 'no-xp'));

SELECT pg_temp.new_candidate('undated-xp');
INSERT INTO experiences (candidate_id, sort_order, company, employment_type)
SELECT id, 0, 'Sans Date SA', 'full_time' FROM candidates WHERE first_name = 'undated-xp';
SELECT pg_temp.ok('seniority: only undated experiences → both NULL',
    (SELECT years_of_experience IS NULL AND years_of_experience_incl_internships IS NULL
       FROM v_candidates WHERE first_name = 'undated-xp'));

-- ---------------------------------------------------------------------------
-- 7. Right to erasure: deleting a document removes everything derived from it
-- ---------------------------------------------------------------------------
DELETE FROM cv_documents WHERE file_name = 'hery_rakotoarison.pdf';
SELECT pg_temp.ok('cascade: candidate deleted', NOT EXISTS (SELECT 1 FROM candidates WHERE first_name = 'Hery'));
SELECT pg_temp.ok('cascade: languages deleted', (SELECT count(*) FROM candidate_languages) = 0);
SELECT pg_temp.ok('cascade: candidate_skills deleted', (SELECT count(*) FROM candidate_skills) = 0);
SELECT pg_temp.ok('cascade: skill catalogue kept (not personal data)',
                  (SELECT count(*) FROM skills WHERE normalized_name LIKE 'test-%') = 2);
SELECT pg_temp.ok('cascade: runs of the document deleted',
                  NOT EXISTS (SELECT 1 FROM extraction_runs r
                              WHERE NOT EXISTS (SELECT 1 FROM cv_documents d WHERE d.id = r.document_id)));

SELECT pg_temp.finish();
ROLLBACK;
