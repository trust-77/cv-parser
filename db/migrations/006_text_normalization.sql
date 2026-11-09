-- 006_text_normalization.sql — step 6 (ADR-024)
--   * ingest_text: line breaks of the PDF layout are not data → whitespace collapsed to one space,
--     a word cut by a hyphen at the end of a line is glued back ("Antanana-⏎rivo" → "Antanana-rivo")
--   * ingest_url (new): a URL never contains whitespace → all removed ("github.com/jean-⏎x" → "github.com/jean-x")
--   * ingest_cv: same body as 003, URL fields read with ingest_url
--   * replay_extraction (new, admin only): re-ingests the stored raw LLM output of a document,
--     without calling the LLM — to apply new normalization rules or a new skill catalogue
-- Runs as the owner (ADR-015). Apply with scripts/migrate.sh.

BEGIN;

SET LOCAL ROLE cv_owner;

INSERT INTO schema_migrations (version) VALUES ('006_text_normalization');

-- ---------------------------------------------------------------------------
-- Text helpers (same signatures → CREATE OR REPLACE keeps owner and grants)
-- ---------------------------------------------------------------------------

-- JSON scalar → single-line trimmed text (NULL if null/empty). An object or array is a structural error.
-- v1 stores every text field on one line, free texts included (docs/ANNOTATION_GUIDE.md).
CREATE OR REPLACE FUNCTION ingest_text(p_value jsonb, p_path text)
RETURNS text
LANGUAGE plpgsql IMMUTABLE
AS $$
DECLARE
    v_text text;
BEGIN
    IF p_value IS NULL OR jsonb_typeof(p_value) = 'null' THEN
        RETURN NULL;
    END IF;
    IF jsonb_typeof(p_value) IN ('object', 'array') THEN
        RAISE EXCEPTION 'invalid payload: % must be a scalar, got %', p_path, jsonb_typeof(p_value)
            USING ERRCODE = 'CV001';
    END IF;
    v_text := p_value #>> '{}';
    -- 1. "word-⏎word": the hyphen is kept (it may be a real one: "auto-⏎entrepreneur"), the break is not
    v_text := regexp_replace(v_text, '(\w)-[ \t\r\u00a0]*\n\s*(\w)', '\1-\2', 'g');
    -- 2. any run of whitespace (line breaks, tabs, non-breaking spaces) → one space
    v_text := regexp_replace(v_text, '[\s\u00a0]+', ' ', 'g');
    RETURN nullif(btrim(v_text), '');
END
$$;

-- JSON scalar → URL without any whitespace (a URL split over two lines of the PDF is joined back).
CREATE FUNCTION ingest_url(p_value jsonb, p_path text)
RETURNS text
LANGUAGE sql IMMUTABLE
AS $$
    SELECT nullif(replace(ingest_text(p_value, p_path), ' ', ''), '')
$$;

-- ---------------------------------------------------------------------------
-- ingest_cv: body of 003_ingest.sql, only the 4 URL fields change (ingest_text → ingest_url)
-- ---------------------------------------------------------------------------

-- Builds (or REPLACES, when reprocessing) the candidate of the run's document from the LLM output.
-- Bad optional values → NULL + reason; quality alerts and LLM warnings → reasons;
-- any reason → 'needs_review', none → 'done'. Structural problems → exception CV001, nothing written.
CREATE OR REPLACE FUNCTION ingest_cv(p_run_id bigint, p_payload jsonb, p_metrics jsonb DEFAULT NULL)
RETURNS TABLE (candidate_id bigint, status text, reasons text[])
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp  -- pg_temp LAST: no hijacking by temp objects
AS $$
#variable_conflict use_column
DECLARE
    v_run        extraction_runs%ROWTYPE;
    v_doc_status text;
    v_reasons    text[] := '{}';
    v_key        text;
    v_c          jsonb;
    v_item       jsonb;
    v_idx        integer;
    v_path       text;
    v_cand_id    bigint;
    v_n_edu      integer := 0;
    v_n_exp      integer := 0;
    v_status     text;
    v_warning    text;
    -- candidate fields
    v_first      text;
    v_last       text;
    v_email      text;
    v_phone      text;
    v_birth      date;
    v_birth_p    date_precision;
    v_ccode      text;
    v_profile    text;
    v_interests  text[];
    -- item fields
    v_a          text;
    v_b          text;
    v_type       text;
    v_code       text;
    v_level      text;
    v_sd         date;
    v_sdp        date_precision;
    v_ed         date;
    v_edp        date_precision;
    v_current    boolean;
    v_skill_id   bigint;
    v_rows       integer;
BEGIN
    -- 1. State: the run must be running and its document processing (locks both rows) ----------
    SELECT * INTO v_run FROM extraction_runs r WHERE r.id = p_run_id FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'extraction run % not found', p_run_id USING ERRCODE = 'CV001';
    END IF;
    IF v_run.status <> 'running' THEN
        RAISE EXCEPTION 'extraction run % is %, expected running', p_run_id, v_run.status USING ERRCODE = 'CV001';
    END IF;
    SELECT d.status INTO v_doc_status FROM cv_documents d WHERE d.id = v_run.document_id FOR UPDATE;
    IF v_doc_status <> 'processing' THEN
        RAISE EXCEPTION 'document % is %, expected processing', v_run.document_id, v_doc_status
            USING ERRCODE = 'CV001';
    END IF;

    -- 2. Structure of the payload ---------------------------------------------------------------
    IF jsonb_typeof(p_payload) IS DISTINCT FROM 'object' THEN
        RAISE EXCEPTION 'invalid payload: root must be an object' USING ERRCODE = 'CV001';
    END IF;
    IF jsonb_typeof(p_payload -> 'candidate') IS DISTINCT FROM 'object' THEN
        RAISE EXCEPTION 'invalid payload: candidate must be an object' USING ERRCODE = 'CV001';
    END IF;
    FOREACH v_key IN ARRAY ARRAY['educations', 'experiences', 'skills', 'languages', 'certifications',
                                 'projects', 'interests', 'warnings'] LOOP
        IF jsonb_typeof(p_payload -> v_key) IS DISTINCT FROM 'array' THEN
            RAISE EXCEPTION 'invalid payload: % must be an array', v_key USING ERRCODE = 'CV001';
        END IF;
    END LOOP;
    FOREACH v_key IN ARRAY ARRAY['educations', 'experiences', 'skills', 'languages', 'certifications',
                                 'projects'] LOOP
        IF EXISTS (SELECT 1 FROM jsonb_array_elements(p_payload -> v_key) e WHERE jsonb_typeof(e) <> 'object') THEN
            RAISE EXCEPTION 'invalid payload: every item of % must be an object', v_key USING ERRCODE = 'CV001';
        END IF;
    END LOOP;

    -- 3. Reprocessing: the previous candidate of this document is replaced (children cascade) ----
    DELETE FROM candidates c WHERE c.document_id = v_run.document_id;

    -- 4. Candidate ------------------------------------------------------------------------------
    v_c := p_payload -> 'candidate';
    v_first := ingest_text(v_c -> 'first_name', 'candidate.first_name');
    v_last  := ingest_text(v_c -> 'last_name', 'candidate.last_name');
    v_phone := ingest_text(v_c -> 'phone', 'candidate.phone');
    SELECT x.value, x.p_reasons INTO v_email, v_reasons
      FROM ingest_pattern(ingest_text(v_c -> 'email', 'candidate.email'), '^[^@\s]+@[^@\s]+$',
                          'candidate.email', v_reasons) x;
    SELECT x.parsed_date, x.parsed_precision, x.p_reasons INTO v_birth, v_birth_p, v_reasons
      FROM ingest_date(v_c -> 'birth_date', 'candidate.birth_date', v_reasons) x;
    SELECT x.value, x.p_reasons INTO v_ccode, v_reasons
      FROM ingest_pattern(upper(ingest_text(v_c #> '{location,country_code}', 'candidate.location.country_code')),
                          '^[A-Z]{2}$', 'candidate.location.country_code', v_reasons) x;
    SELECT x.code, x.p_reasons INTO v_profile, v_reasons
      FROM ingest_ref(ingest_text(v_c -> 'profile_category', 'candidate.profile_category'),
                      'ref_profile_category', 'candidate.profile_category', v_reasons) x;
    v_interests := ingest_text_array(p_payload -> 'interests', 'interests');

    INSERT INTO candidates (document_id, extraction_run_id, first_name, last_name, headline,
                            birth_date, birth_date_precision, city, country, country_code, email, phone,
                            linkedin_url, github_url, website_url, summary, profile_category, interests)
    VALUES (v_run.document_id, v_run.id, v_first, v_last, ingest_text(v_c -> 'headline', 'candidate.headline'),
            v_birth, v_birth_p,
            ingest_text(v_c #> '{location,city}', 'candidate.location.city'),
            ingest_text(v_c #> '{location,country}', 'candidate.location.country'),
            v_ccode, v_email, v_phone,
            ingest_url(v_c -> 'linkedin_url', 'candidate.linkedin_url'),
            ingest_url(v_c -> 'github_url', 'candidate.github_url'),
            ingest_url(v_c -> 'website_url', 'candidate.website_url'),
            ingest_text(v_c -> 'summary', 'candidate.summary'),
            v_profile, v_interests)
    RETURNING id INTO v_cand_id;

    -- 5. Educations (sort_order = index in the payload, so reasons and rows share the same index)
    FOR v_item, v_idx IN
        SELECT e, (o - 1)::integer FROM jsonb_array_elements(p_payload -> 'educations') WITH ORDINALITY AS t(e, o)
    LOOP
        v_path := format('educations[%s]', v_idx);
        v_a := ingest_text(v_item -> 'degree', v_path || '.degree');
        v_b := ingest_text(v_item -> 'institution', v_path || '.institution');
        IF v_a IS NULL AND v_b IS NULL THEN
            v_reasons := array_append(v_reasons, v_path || ': neither degree nor institution, ignored');
            CONTINUE;
        END IF;
        SELECT x.parsed_date, x.parsed_precision, x.p_reasons INTO v_sd, v_sdp, v_reasons
          FROM ingest_date(v_item -> 'start_date', v_path || '.start_date', v_reasons) x;
        SELECT x.parsed_date, x.parsed_precision, x.p_reasons INTO v_ed, v_edp, v_reasons
          FROM ingest_date(v_item -> 'end_date', v_path || '.end_date', v_reasons) x;
        IF v_sd IS NOT NULL AND v_ed IS NOT NULL AND period_end_exclusive(v_ed, v_edp) <= v_sd THEN
            v_reasons := array_append(v_reasons, v_path || ': end_date before start_date, end_date ignored');
            v_ed := NULL;
            v_edp := NULL;
        END IF;
        SELECT x.value, x.p_reasons INTO v_code, v_reasons
          FROM ingest_pattern(upper(ingest_text(v_item #> '{location,country_code}', v_path || '.location.country_code')),
                              '^[A-Z]{2}$', v_path || '.location.country_code', v_reasons) x;

        INSERT INTO educations (candidate_id, sort_order, degree, field_of_study, institution, city, country,
                                country_code, period_raw, start_date, start_date_precision, end_date,
                                end_date_precision, is_current)
        VALUES (v_cand_id, v_idx, v_a, ingest_text(v_item -> 'field_of_study', v_path || '.field_of_study'), v_b,
                ingest_text(v_item #> '{location,city}', v_path || '.location.city'),
                ingest_text(v_item #> '{location,country}', v_path || '.location.country'),
                v_code, ingest_text(v_item -> 'period_raw', v_path || '.period_raw'),
                v_sd, v_sdp, v_ed, v_edp, coalesce((v_item ->> 'is_current')::boolean, false));
        v_n_edu := v_n_edu + 1;
    END LOOP;

    -- 6. Experiences ----------------------------------------------------------------------------
    FOR v_item, v_idx IN
        SELECT e, (o - 1)::integer FROM jsonb_array_elements(p_payload -> 'experiences') WITH ORDINALITY AS t(e, o)
    LOOP
        v_path := format('experiences[%s]', v_idx);
        v_a := ingest_text(v_item -> 'job_title', v_path || '.job_title');
        v_b := ingest_text(v_item -> 'company', v_path || '.company');
        IF v_a IS NULL AND v_b IS NULL THEN
            v_reasons := array_append(v_reasons, v_path || ': neither job_title nor company, ignored');
            CONTINUE;
        END IF;
        v_current := coalesce((v_item ->> 'is_current')::boolean, false);
        SELECT x.parsed_date, x.parsed_precision, x.p_reasons INTO v_sd, v_sdp, v_reasons
          FROM ingest_date(v_item -> 'start_date', v_path || '.start_date', v_reasons) x;
        SELECT x.parsed_date, x.parsed_precision, x.p_reasons INTO v_ed, v_edp, v_reasons
          FROM ingest_date(v_item -> 'end_date', v_path || '.end_date', v_reasons) x;
        IF v_current AND v_ed IS NOT NULL THEN
            v_reasons := array_append(v_reasons, v_path || ': ongoing experience with an end_date, end_date ignored');
            v_ed := NULL;
            v_edp := NULL;
        END IF;
        IF v_sd IS NOT NULL AND v_ed IS NOT NULL AND period_end_exclusive(v_ed, v_edp) <= v_sd THEN
            v_reasons := array_append(v_reasons, v_path || ': end_date before start_date, end_date ignored');
            v_ed := NULL;
            v_edp := NULL;
        END IF;
        SELECT x.code, x.p_reasons INTO v_type, v_reasons
          FROM ingest_ref(ingest_text(v_item -> 'employment_type', v_path || '.employment_type'),
                          'ref_employment_type', v_path || '.employment_type', v_reasons) x;
        SELECT x.value, x.p_reasons INTO v_code, v_reasons
          FROM ingest_pattern(upper(ingest_text(v_item #> '{location,country_code}', v_path || '.location.country_code')),
                              '^[A-Z]{2}$', v_path || '.location.country_code', v_reasons) x;

        INSERT INTO experiences (candidate_id, sort_order, job_title, company, employment_type_raw, employment_type,
                                 city, country, country_code, period_raw, start_date, start_date_precision,
                                 end_date, end_date_precision, is_current, description, technologies)
        VALUES (v_cand_id, v_idx, v_a, v_b,
                ingest_text(v_item -> 'employment_type_raw', v_path || '.employment_type_raw'), v_type,
                ingest_text(v_item #> '{location,city}', v_path || '.location.city'),
                ingest_text(v_item #> '{location,country}', v_path || '.location.country'),
                v_code, ingest_text(v_item -> 'period_raw', v_path || '.period_raw'),
                v_sd, v_sdp, v_ed, v_edp, v_current,
                ingest_text(v_item -> 'description', v_path || '.description'),
                ingest_text_array(v_item -> 'technologies', v_path || '.technologies'));
        v_n_exp := v_n_exp + 1;
    END LOOP;

    -- 7. Skills: resolved through the alias dictionary; duplicates ('JS' + 'JavaScript') → first kept
    FOR v_item, v_idx IN
        SELECT e, (o - 1)::integer FROM jsonb_array_elements(p_payload -> 'skills') WITH ORDINALITY AS t(e, o)
    LOOP
        v_path := format('skills[%s]', v_idx);
        v_a := ingest_text(v_item -> 'name', v_path || '.name');
        IF v_a IS NULL THEN
            RAISE EXCEPTION 'invalid payload: %.name is required', v_path USING ERRCODE = 'CV001';
        END IF;
        SELECT x.code, x.p_reasons INTO v_type, v_reasons
          FROM ingest_ref(ingest_text(v_item -> 'category', v_path || '.category'),
                          'ref_skill_category', v_path || '.category', v_reasons) x;
        v_skill_id := resolve_skill(v_a, v_type);
        INSERT INTO candidate_skills (candidate_id, skill_id, raw_name, sort_order)
        VALUES (v_cand_id, v_skill_id, v_a, v_idx)
        ON CONFLICT (candidate_id, skill_id) DO NOTHING;
    END LOOP;

    -- 8. Languages ------------------------------------------------------------------------------
    FOR v_item, v_idx IN
        SELECT e, (o - 1)::integer FROM jsonb_array_elements(p_payload -> 'languages') WITH ORDINALITY AS t(e, o)
    LOOP
        v_path := format('languages[%s]', v_idx);
        v_a := ingest_text(v_item -> 'name', v_path || '.name');
        IF v_a IS NULL THEN
            RAISE EXCEPTION 'invalid payload: %.name is required', v_path USING ERRCODE = 'CV001';
        END IF;
        SELECT x.value, x.p_reasons INTO v_code, v_reasons
          FROM ingest_pattern(lower(ingest_text(v_item -> 'language_code', v_path || '.language_code')),
                              '^[a-z]{2}$', v_path || '.language_code', v_reasons) x;
        v_level := ingest_text(v_item -> 'level', v_path || '.level');
        v_level := CASE WHEN v_level ~* '^[abc][12]$' THEN upper(v_level) ELSE lower(v_level) END;
        SELECT x.code, x.p_reasons INTO v_level, v_reasons
          FROM ingest_ref(v_level, 'ref_language_level', v_path || '.level', v_reasons) x;

        INSERT INTO candidate_languages (candidate_id, sort_order, name_raw, language_code, level_raw, level)
        VALUES (v_cand_id, v_idx, v_a, v_code, ingest_text(v_item -> 'level_raw', v_path || '.level_raw'), v_level)
        ON CONFLICT (candidate_id, language_code) DO NOTHING;
        GET DIAGNOSTICS v_rows = ROW_COUNT;
        IF v_rows = 0 THEN
            v_reasons := array_append(v_reasons, format('%s: language %L listed twice, ignored', v_path, v_code));
        END IF;
    END LOOP;

    -- 9. Certifications -------------------------------------------------------------------------
    FOR v_item, v_idx IN
        SELECT e, (o - 1)::integer FROM jsonb_array_elements(p_payload -> 'certifications') WITH ORDINALITY AS t(e, o)
    LOOP
        v_path := format('certifications[%s]', v_idx);
        v_a := ingest_text(v_item -> 'name', v_path || '.name');
        IF v_a IS NULL THEN
            RAISE EXCEPTION 'invalid payload: %.name is required', v_path USING ERRCODE = 'CV001';
        END IF;
        SELECT x.parsed_date, x.parsed_precision, x.p_reasons INTO v_sd, v_sdp, v_reasons
          FROM ingest_date(v_item -> 'issued_date', v_path || '.issued_date', v_reasons) x;
        INSERT INTO certifications (candidate_id, sort_order, name, issuer, issued_date, issued_date_precision)
        VALUES (v_cand_id, v_idx, v_a, ingest_text(v_item -> 'issuer', v_path || '.issuer'), v_sd, v_sdp);
    END LOOP;

    -- 10. Projects ------------------------------------------------------------------------------
    FOR v_item, v_idx IN
        SELECT e, (o - 1)::integer FROM jsonb_array_elements(p_payload -> 'projects') WITH ORDINALITY AS t(e, o)
    LOOP
        v_path := format('projects[%s]', v_idx);
        v_a := ingest_text(v_item -> 'name', v_path || '.name');
        v_b := ingest_text(v_item -> 'description', v_path || '.description');
        IF v_a IS NULL AND v_b IS NULL THEN
            v_reasons := array_append(v_reasons, v_path || ': neither name nor description, ignored');
            CONTINUE;
        END IF;
        INSERT INTO projects (candidate_id, sort_order, name, description, technologies, url)
        VALUES (v_cand_id, v_idx, v_a, v_b,
                ingest_text_array(v_item -> 'technologies', v_path || '.technologies'),
                ingest_url(v_item -> 'url', v_path || '.url'));
    END LOOP;

    -- 11. Quality checks (docs/WORKFLOW.md §3) and LLM warnings ----------------------------------
    IF v_first IS NULL AND v_last IS NULL THEN
        v_reasons := array_append(v_reasons, 'quality: no first name nor last name');
    END IF;
    IF v_email IS NULL AND v_phone IS NULL THEN
        v_reasons := array_append(v_reasons, 'quality: no email nor phone');
    END IF;
    IF v_n_edu = 0 AND v_n_exp = 0 THEN
        v_reasons := array_append(v_reasons, 'quality: no experience nor education');
    END IF;
    FOREACH v_warning IN ARRAY ingest_text_array(p_payload -> 'warnings', 'warnings') LOOP
        v_reasons := array_append(v_reasons, 'llm: ' || v_warning);
    END LOOP;

    -- 12. Final statuses ------------------------------------------------------------------------
    v_status := CASE WHEN cardinality(v_reasons) = 0 THEN 'done' ELSE 'needs_review' END;

    UPDATE extraction_runs r
       SET status          = 'succeeded',
           finished_at     = clock_timestamp(),
           raw_llm_output  = p_payload,
           input_tokens    = (p_metrics ->> 'input_tokens')::integer,
           output_tokens   = (p_metrics ->> 'output_tokens')::integer,
           llm_duration_ms = (p_metrics ->> 'llm_duration_ms')::integer
     WHERE r.id = p_run_id;

    UPDATE cv_documents d
       SET status = v_status,
           status_reason = nullif(array_to_string(v_reasons, E'\n'), '')
     WHERE d.id = v_run.document_id;

    RETURN QUERY SELECT v_cand_id, v_status, v_reasons;
END
$$;

-- ---------------------------------------------------------------------------
-- Replay: re-ingestion of a stored LLM output, without LLM call
-- ---------------------------------------------------------------------------

-- A replay run points to the LLM run whose output it re-used (same document: composite FK).
-- It never called the LLM: no n8n execution, no token.
ALTER TABLE extraction_runs
    ADD COLUMN replay_of_run_id bigint,
    ADD CONSTRAINT extraction_runs_replay_fk
        FOREIGN KEY (replay_of_run_id, document_id) REFERENCES extraction_runs (id, document_id)
        ON DELETE SET NULL (replay_of_run_id),
    ADD CONSTRAINT extraction_runs_replay_no_llm
        CHECK (replay_of_run_id IS NULL
               OR (n8n_execution_id IS NULL AND input_tokens IS NULL AND output_tokens IS NULL
                   AND llm_duration_ms IS NULL));

COMMENT ON COLUMN extraction_runs.replay_of_run_id IS
    'set by replay_extraction(): the LLM run whose raw output was re-ingested (no LLM call in this run)';

-- Re-applies the CURRENT normalization (ingest_cv, skill catalogue) to the last LLM output of a
-- document. The candidate is rebuilt, the document gets a new status. Admin only (not granted):
-- it rewrites business data, it is a maintenance tool, not part of the pipeline.
CREATE FUNCTION replay_extraction(p_document_id bigint)
RETURNS TABLE (run_id bigint, candidate_id bigint, status text, reasons text[])
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp  -- pg_temp LAST: no hijacking by temp objects
AS $$
#variable_conflict use_column
DECLARE
    v_status text;
    v_src    extraction_runs%ROWTYPE;
    v_run_id bigint;
BEGIN
    SELECT d.status INTO v_status FROM cv_documents d WHERE d.id = p_document_id FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'document % not found', p_document_id USING ERRCODE = 'CV001';
    END IF;
    IF v_status NOT IN ('done', 'needs_review') THEN
        RAISE EXCEPTION 'document % is %, expected done or needs_review', p_document_id, v_status
            USING ERRCODE = 'CV001';
    END IF;

    SELECT * INTO v_src
      FROM extraction_runs r
     WHERE r.document_id = p_document_id AND r.status = 'succeeded' AND r.raw_llm_output IS NOT NULL
     ORDER BY r.id DESC
     LIMIT 1;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'document % has no stored LLM output to replay', p_document_id USING ERRCODE = 'CV001';
    END IF;

    UPDATE cv_documents d SET status = 'processing', status_reason = NULL WHERE d.id = p_document_id;

    -- a replay of a replay still points to the original LLM run
    INSERT INTO extraction_runs (document_id, llm_provider, llm_model, prompt_version, schema_version,
                                 replay_of_run_id)
    VALUES (p_document_id, v_src.llm_provider, v_src.llm_model, v_src.prompt_version, v_src.schema_version,
            coalesce(v_src.replay_of_run_id, v_src.id))
    RETURNING id INTO v_run_id;

    RETURN QUERY
    SELECT v_run_id, i.candidate_id, i.status, i.reasons
      FROM ingest_cv(v_run_id, v_src.raw_llm_output) i;
END
$$;

-- The API may show that a run is a replay (column-level grants, see 004_roles.sql).
GRANT SELECT (replay_of_run_id) ON extraction_runs TO cv_api;

COMMIT;
