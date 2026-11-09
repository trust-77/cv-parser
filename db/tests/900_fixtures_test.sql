-- End-to-end on the test CVs: each tests/fixtures/expected/*.json (= perfect LLM output for the PDF of the
-- same name) goes through the real pipeline functions, as the cv_ingest role. Run by scripts/check_db.sh.
\set ON_ERROR_STOP on
\set QUIET on
\o /dev/null

BEGIN;
\ir _helpers.sql

CREATE TEMP TABLE fx (name text PRIMARY KEY, sha text, payload jsonb, run_id bigint, candidate_id bigint,
                      status text, reasons text[]) ON COMMIT DROP;
INSERT INTO fx (name, sha, payload)
SELECT name, pg_temp.sha(name), pg_read_file(format('/fixtures/expected/%s.json', name))::jsonb
FROM unnest(ARRAY['cv_01_single_column', 'cv_02_two_columns', 'cv_03_trap']) AS name;

-- The whole pipeline runs as cv_ingest, the role n8n will use. It only needs the test's own
-- scratch table; everything else goes through the pipeline functions.
GRANT SELECT, UPDATE ON fx TO cv_ingest;
SET LOCAL ROLE cv_ingest;
UPDATE fx SET run_id = (
    SELECT s.run_id
    FROM register_document(fx.name || '.pdf', fx.sha, 30000, 'exec-' || fx.name) r,
         start_extraction(r.document_id, repeat('texte extrait ', 30), 'test', 'perfect-llm', 'extract_cv.v1',
                          '1.1.0', 'exec-' || fx.name) s);
UPDATE fx SET (candidate_id, status, reasons) = (SELECT i.candidate_id, i.status, i.reasons
                                                 FROM ingest_cv(fx.run_id, fx.payload) i);
RESET ROLE;

SELECT pg_temp.ok(format('%s: ingested as done', name), status = 'done', array_to_string(reasons, ' | '))
FROM fx ORDER BY name;

-- ---------------------------------------------------------------------------
-- cv_01 (single column): standard profile, its skills all resolve to the curated catalogue (007)
-- ---------------------------------------------------------------------------
SELECT pg_temp.ok('cv_01: 6 skills, all curated (Power BI, Pandas, R… added by 007)',
    (SELECT count(*) = 6 AND bool_and(s.is_curated)
       FROM candidate_skills cs JOIN skills s ON s.id = cs.skill_id
      WHERE cs.candidate_id = (SELECT candidate_id FROM fx WHERE name = 'cv_01_single_column')));
SELECT pg_temp.ok('cv_01: internship counted only in the second indicator',
    (SELECT years_of_experience_incl_internships > years_of_experience AND years_of_experience > 4
       FROM v_candidates WHERE id = (SELECT candidate_id FROM fx WHERE name = 'cv_01_single_column')));

-- ---------------------------------------------------------------------------
-- cv_02 (two columns): freelance without company kept, project and certification month
-- ---------------------------------------------------------------------------
SELECT pg_temp.ok('cv_02: freelance experience without company is kept',
    EXISTS (SELECT 1 FROM experiences WHERE candidate_id = (SELECT candidate_id FROM fx WHERE name = 'cv_02_two_columns')
              AND company IS NULL AND employment_type = 'freelance'));
SELECT pg_temp.ok('cv_02: certification dated with month precision, 1 project',
    (SELECT issued_date = '2022-03-01' AND issued_date_precision = 'month' FROM certifications
      WHERE candidate_id = (SELECT candidate_id FROM fx WHERE name = 'cv_02_two_columns'))
    AND (SELECT count(*) = 1 FROM projects WHERE candidate_id = (SELECT candidate_id FROM fx WHERE name = 'cv_02_two_columns')));

-- ---------------------------------------------------------------------------
-- cv_03 (trap)
-- ---------------------------------------------------------------------------
SELECT pg_temp.ok('cv_03: 9 raw skills → 6 normalized (JS/JavaScript, PostgreSQL/Postgres, Python/python merged)',
    (SELECT count(*) FROM candidate_skills WHERE candidate_id = (SELECT candidate_id FROM fx WHERE name = 'cv_03_trap')) = 6,
    (SELECT string_agg(s.normalized_name || '←' || cs.raw_name, ', ' ORDER BY cs.sort_order)
       FROM candidate_skills cs JOIN skills s ON s.id = cs.skill_id
      WHERE cs.candidate_id = (SELECT candidate_id FROM fx WHERE name = 'cv_03_trap')));
SELECT pg_temp.ok('cv_03: first occurrence kept as raw name (JS for javascript)',
    (SELECT cs.raw_name = 'JS' FROM candidate_skills cs JOIN skills s ON s.id = cs.skill_id
      WHERE cs.candidate_id = (SELECT candidate_id FROM fx WHERE name = 'cv_03_trap') AND s.normalized_name = 'javascript'));
SELECT pg_temp.ok('cv_03: "Juin 2023 – 2023" accepted as month → year',
    EXISTS (SELECT 1 FROM experiences WHERE candidate_id = (SELECT candidate_id FROM fx WHERE name = 'cv_03_trap')
              AND start_date = '2023-06-01' AND start_date_precision = 'month'
              AND end_date = '2023-01-01' AND end_date_precision = 'year'));
SELECT pg_temp.ok('cv_03: ongoing Master with planned end date',
    EXISTS (SELECT 1 FROM educations WHERE candidate_id = (SELECT candidate_id FROM fx WHERE name = 'cv_03_trap')
              AND is_current AND end_date = '2027-09-01'));
SELECT pg_temp.ok('cv_03: city without country → no country_code',
    (SELECT city = 'Antananarivo' AND country IS NULL AND country_code IS NULL
       FROM candidates WHERE id = (SELECT candidate_id FROM fx WHERE name = 'cv_03_trap')));
SELECT pg_temp.ok('cv_03: apprenticeship counted, internship only in incl_internships (+214 days)',
    (SELECT years_of_experience = round((current_date - date '2024-09-01') / 365.25, 1)
            AND years_of_experience_incl_internships = round((current_date - date '2024-09-01' + 214) / 365.25, 1)
       FROM v_candidates WHERE id = (SELECT candidate_id FROM fx WHERE name = 'cv_03_trap')),
    (SELECT years_of_experience || ' / ' || years_of_experience_incl_internships
       FROM v_candidates WHERE id = (SELECT candidate_id FROM fx WHERE name = 'cv_03_trap')));
SELECT pg_temp.ok('cv_03: ambiguous language level kept raw, not normalized',
    EXISTS (SELECT 1 FROM candidate_languages WHERE candidate_id = (SELECT candidate_id FROM fx WHERE name = 'cv_03_trap')
              AND language_code = 'en' AND level IS NULL AND level_raw = 'lu, écrit'));

SELECT pg_temp.finish();
ROLLBACK;
