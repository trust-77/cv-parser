-- 003_ingest.sql — write API used by n8n (ADR-014) + personal data purge (ADR-016)
-- n8n only orchestrates; validation, normalization and quality checks live here, in one transaction.
--
--   register_document()  file detected        → new | retry | duplicate | purged
--   start_extraction()   text extracted       → run created, or document failed (no text layer)
--   ingest_cv()          LLM output received  → candidate (re)built, status done | needs_review
--   mark_failed()        any error            → document + running run marked failed
--   purge_candidate()    erasure / retention  → personal data deleted, hash kept (admin only)
--
-- Structural errors raise SQLSTATE 'CV001' (custom class "CV" = this project): the whole call is
-- rolled back and n8n must call mark_failed() in a NEW transaction.

BEGIN;

INSERT INTO schema_migrations (version) VALUES ('003_ingest');

-- ---------------------------------------------------------------------------
-- Pure helpers
-- ---------------------------------------------------------------------------

-- 'YYYY' | 'YYYY-MM' | 'YYYY-MM-DD' → (first day of the period, precision). NULL pair if invalid,
-- including impossible dates ('2020-02-30') and years outside 1900–2100 (almost always a typo).
CREATE FUNCTION parse_partial_date(p_text text, OUT parsed_date date, OUT parsed_precision date_precision)
LANGUAGE plpgsql IMMUTABLE
AS $$
DECLARE
    m  text[];
    y  integer;
    mo integer;
    d  integer;
BEGIN
    m := regexp_match(btrim(p_text), '^([0-9]{4})(?:-([0-9]{2})(?:-([0-9]{2}))?)?$');
    IF m IS NULL THEN
        RETURN;
    END IF;
    y := m[1]::integer;
    IF y NOT BETWEEN 1900 AND 2100 THEN
        RETURN;
    END IF;
    IF m[2] IS NULL THEN
        parsed_date := make_date(y, 1, 1);
        parsed_precision := 'year';
        RETURN;
    END IF;
    mo := m[2]::integer;
    IF mo NOT BETWEEN 1 AND 12 THEN
        RETURN;
    END IF;
    IF m[3] IS NULL THEN
        parsed_date := make_date(y, mo, 1);
        parsed_precision := 'month';
        RETURN;
    END IF;
    d := m[3]::integer;
    -- compare with the last day of that month: rejects 2020-02-30, accepts 2020-02-29
    IF d < 1 OR d > extract(day FROM make_date(y, mo, 1) + interval '1 month - 1 day') THEN
        RETURN;
    END IF;
    parsed_date := make_date(y, mo, d);
    parsed_precision := 'day';
END
$$;

-- 'JavaScript  ' → 'javascript' (same rule as the CHECK on skills.normalized_name)
CREATE FUNCTION normalize_skill_name(p_name text)
RETURNS text
LANGUAGE sql IMMUTABLE STRICT
AS $$
    SELECT lower(regexp_replace(btrim(p_name), '\s+', ' ', 'g'))
$$;

-- JSON scalar → trimmed text (NULL if null/empty). An object or array is a structural error.
CREATE FUNCTION ingest_text(p_value jsonb, p_path text)
RETURNS text
LANGUAGE plpgsql IMMUTABLE
AS $$
BEGIN
    IF p_value IS NULL OR jsonb_typeof(p_value) = 'null' THEN
        RETURN NULL;
    END IF;
    IF jsonb_typeof(p_value) IN ('object', 'array') THEN
        RAISE EXCEPTION 'invalid payload: % must be a scalar, got %', p_path, jsonb_typeof(p_value)
            USING ERRCODE = 'CV001';
    END IF;
    RETURN nullif(btrim(p_value #>> '{}'), '');
END
$$;

-- JSON array of strings → text[] (empty items dropped, order kept). Missing/null → '{}'.
CREATE FUNCTION ingest_text_array(p_value jsonb, p_path text)
RETURNS text[]
LANGUAGE plpgsql IMMUTABLE
AS $$
BEGIN
    IF p_value IS NULL OR jsonb_typeof(p_value) = 'null' THEN
        RETURN '{}';
    END IF;
    IF jsonb_typeof(p_value) <> 'array' THEN
        RAISE EXCEPTION 'invalid payload: % must be an array', p_path USING ERRCODE = 'CV001';
    END IF;
    RETURN ARRAY(
        SELECT t.value
        FROM jsonb_array_elements(p_value) WITH ORDINALITY AS a(item, ord)
        CROSS JOIN LATERAL (SELECT ingest_text(a.item, format('%s[%s]', p_path, a.ord - 1)) AS value) t
        WHERE t.value IS NOT NULL
        ORDER BY a.ord);
END
$$;

-- The helpers below never fail on a bad value: they return NULL and append a reason
-- (INOUT p_reasons), so that one bad optional field does not lose the whole CV.

CREATE FUNCTION ingest_date(p_value jsonb, p_path text, INOUT p_reasons text[],
                            OUT parsed_date date, OUT parsed_precision date_precision)
LANGUAGE plpgsql IMMUTABLE
AS $$
DECLARE
    v_text text := ingest_text(p_value, p_path);
    r      record;
BEGIN
    SELECT * INTO r FROM parse_partial_date(v_text);
    parsed_date := r.parsed_date;
    parsed_precision := r.parsed_precision;
    IF v_text IS NOT NULL AND parsed_date IS NULL THEN
        p_reasons := array_append(p_reasons, format('%s: invalid date %L, ignored', p_path, v_text));
    END IF;
END
$$;

-- Value must match p_regex (after the caller's normalization), otherwise NULL + reason.
CREATE FUNCTION ingest_pattern(p_text text, p_regex text, p_path text, INOUT p_reasons text[], OUT value text)
LANGUAGE plpgsql IMMUTABLE
AS $$
BEGIN
    IF p_text IS NULL OR p_text ~ p_regex THEN
        value := p_text;
    ELSE
        p_reasons := array_append(p_reasons, format('%s: invalid value %L, ignored', p_path, p_text));
    END IF;
END
$$;

-- Value must exist in a reference table (closed taxonomy), otherwise NULL + reason.
CREATE FUNCTION ingest_ref(p_text text, p_ref_table text, p_path text, INOUT p_reasons text[], OUT code text)
LANGUAGE plpgsql STABLE
AS $$
DECLARE
    v_exists boolean;
BEGIN
    IF p_text IS NULL THEN
        RETURN;
    END IF;
    EXECUTE format('SELECT EXISTS (SELECT 1 FROM %I WHERE code = $1)', p_ref_table) INTO v_exists USING p_text;
    IF v_exists THEN
        code := p_text;
    ELSE
        p_reasons := array_append(p_reasons, format('%s: %L not in %s, ignored', p_path, p_text, p_ref_table));
    END IF;
END
$$;

-- Raw skill name → skill id: alias, then exact normalized name, else a new non-curated skill.
-- INSERT … ON CONFLICT DO NOTHING + re-read is safe when 2 executions create the same skill at once.
CREATE FUNCTION resolve_skill(p_raw_name text, p_category text)
RETURNS bigint
LANGUAGE plpgsql
AS $$
DECLARE
    v_norm text := normalize_skill_name(p_raw_name);
    v_id   bigint;
BEGIN
    SELECT a.skill_id INTO v_id FROM skill_aliases a WHERE a.alias = v_norm;
    IF v_id IS NULL THEN
        SELECT s.id INTO v_id FROM skills s WHERE s.normalized_name = v_norm;
    END IF;
    IF v_id IS NULL THEN
        INSERT INTO skills (normalized_name, category, is_curated)
        VALUES (v_norm, coalesce(p_category, 'other'), false)
        ON CONFLICT (normalized_name) DO NOTHING
        RETURNING id INTO v_id;
    END IF;
    IF v_id IS NULL THEN  -- created meanwhile by a concurrent transaction
        SELECT s.id INTO v_id FROM skills s WHERE s.normalized_name = v_norm;
    END IF;
    RETURN v_id;
END
$$;

-- ---------------------------------------------------------------------------
-- Pipeline API (SECURITY DEFINER: callers need EXECUTE only, see 004_roles.sql)
-- ---------------------------------------------------------------------------

-- Atomic "register or skip" for a detected file, keyed by SHA-256.
--   new       : unknown hash → document created in 'processing'
--   retry     : known hash, previous attempt 'failed' → back to 'processing'
--   duplicate : known hash, any other status → nothing to do
--   purged    : known hash of a purged document → the file must be deleted, never reprocessed
CREATE FUNCTION register_document(p_file_name text, p_sha256 text, p_size_bytes bigint, p_execution_id text)
RETURNS TABLE (document_id bigint, outcome text)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp  -- pg_temp LAST: no hijacking by temp objects
AS $$
#variable_conflict use_column
BEGIN
    -- One statement = no race window between "does it exist?" and "insert it".
    -- xmax = 0 on the returned row means it was INSERTED (an UPDATE sets xmax): new vs retry.
    RETURN QUERY
    INSERT INTO cv_documents AS d (file_name, file_sha256, file_size_bytes, status, last_execution_id)
    VALUES (p_file_name, lower(p_sha256), p_size_bytes, 'processing', p_execution_id)
    ON CONFLICT (file_sha256) DO UPDATE
        SET file_name         = EXCLUDED.file_name,
            file_size_bytes   = EXCLUDED.file_size_bytes,
            status            = 'processing',
            status_reason     = NULL,
            last_execution_id = EXCLUDED.last_execution_id
        WHERE d.status = 'failed'
    RETURNING d.id, CASE WHEN d.xmax = 0 THEN 'new' ELSE 'retry' END;

    IF NOT FOUND THEN
        RETURN QUERY
        SELECT d.id, CASE WHEN d.status = 'purged' THEN 'purged' ELSE 'duplicate' END
        FROM cv_documents d
        WHERE d.file_sha256 = lower(p_sha256);
    END IF;
END
$$;

-- Stores the extracted text, then either opens an extraction run or fails the document
-- when the text is too short (scanned PDF without text layer, ADR-002).
CREATE FUNCTION start_extraction(p_document_id bigint, p_raw_text text, p_llm_provider text,
                                 p_llm_model text, p_prompt_version text, p_schema_version text,
                                 p_execution_id text, p_min_text_length integer DEFAULT 200)
RETURNS TABLE (run_id bigint, outcome text)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp  -- pg_temp LAST: no hijacking by temp objects
AS $$
#variable_conflict use_column
DECLARE
    v_run_id bigint;
BEGIN
    UPDATE cv_documents d
       SET raw_text = p_raw_text, last_execution_id = p_execution_id
     WHERE d.id = p_document_id AND d.status = 'processing';
    IF NOT FOUND THEN
        RAISE EXCEPTION 'document % not found or not in processing', p_document_id USING ERRCODE = 'CV001';
    END IF;

    IF length(btrim(coalesce(p_raw_text, ''))) < p_min_text_length THEN
        UPDATE cv_documents d
           SET status = 'failed',
               status_reason = format('no_text_layer: %s characters extracted (minimum %s)',
                                      length(btrim(coalesce(p_raw_text, ''))), p_min_text_length)
         WHERE d.id = p_document_id;
        RETURN QUERY SELECT NULL::bigint, 'no_text_layer';
        RETURN;
    END IF;

    INSERT INTO extraction_runs (document_id, llm_provider, llm_model, prompt_version, schema_version,
                                 n8n_execution_id)
    VALUES (p_document_id, p_llm_provider, p_llm_model, p_prompt_version, p_schema_version, p_execution_id)
    RETURNING id INTO v_run_id;

    RETURN QUERY SELECT v_run_id, 'started';
END
$$;

-- Builds (or REPLACES, when reprocessing) the candidate of the run's document from the LLM output.
-- Bad optional values → NULL + reason; quality alerts and LLM warnings → reasons;
-- any reason → 'needs_review', none → 'done'. Structural problems → exception CV001, nothing written.
CREATE FUNCTION ingest_cv(p_run_id bigint, p_payload jsonb, p_metrics jsonb DEFAULT NULL)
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
            ingest_text(v_c -> 'linkedin_url', 'candidate.linkedin_url'),
            ingest_text(v_c -> 'github_url', 'candidate.github_url'),
            ingest_text(v_c -> 'website_url', 'candidate.website_url'),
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
                ingest_text(v_item -> 'url', v_path || '.url'));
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

-- Marks the document of an n8n execution as failed, with its running run (if any).
-- Keyed by execution id so that the Error Trigger workflow, which only knows the execution,
-- can call it. Returns the document id, or NULL if the execution had not registered a document
-- (error before register_document) or the document is no longer processing.
-- The raw LLM output can be passed to keep it for audit (it was rolled back with ingest_cv).
CREATE FUNCTION mark_failed(p_execution_id text, p_reason text, p_raw_output jsonb DEFAULT NULL,
                            p_metrics jsonb DEFAULT NULL)
RETURNS bigint
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp  -- pg_temp LAST: no hijacking by temp objects
AS $$
#variable_conflict use_column
DECLARE
    v_doc_id bigint;
    v_reason text := coalesce(nullif(btrim(p_reason), ''), 'unknown error');
BEGIN
    SELECT d.id INTO v_doc_id
      FROM cv_documents d
     WHERE d.last_execution_id = p_execution_id AND d.status = 'processing'
       FOR UPDATE;
    IF NOT FOUND THEN
        RETURN NULL;
    END IF;

    UPDATE extraction_runs r
       SET status          = 'failed',
           error_message   = v_reason,
           finished_at     = clock_timestamp(),
           raw_llm_output  = coalesce(p_raw_output, r.raw_llm_output),
           input_tokens    = coalesce((p_metrics ->> 'input_tokens')::integer, r.input_tokens),
           output_tokens   = coalesce((p_metrics ->> 'output_tokens')::integer, r.output_tokens),
           llm_duration_ms = coalesce((p_metrics ->> 'llm_duration_ms')::integer, r.llm_duration_ms)
     WHERE r.document_id = v_doc_id AND r.status = 'running';

    UPDATE cv_documents d
       SET status = 'failed', status_reason = v_reason
     WHERE d.id = v_doc_id;

    RETURN v_doc_id;
END
$$;

-- ---------------------------------------------------------------------------
-- Personal data (ADR-016) — admin only (cv_owner), never granted to n8n or the API
-- ---------------------------------------------------------------------------

-- Deletes everything personal derived from a CV and turns the document into a tombstone:
-- only the SHA-256 remains, so that the same file is recognized ('purged') and never re-ingested.
-- The PDF file itself (data/processed or data/failed) is outside the database: delete it too.
CREATE FUNCTION purge_candidate(p_document_id bigint, p_reason text DEFAULT 'erasure request')
RETURNS TABLE (document_id bigint, purged_at timestamptz)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp  -- pg_temp LAST: no hijacking by temp objects
AS $$
#variable_conflict use_column
DECLARE
    v_status text;
BEGIN
    SELECT d.status INTO v_status FROM cv_documents d WHERE d.id = p_document_id FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'document % not found', p_document_id USING ERRCODE = 'CV001';
    END IF;
    IF v_status = 'processing' THEN
        RAISE EXCEPTION 'document % is being processed, retry later', p_document_id USING ERRCODE = 'CV001';
    END IF;

    DELETE FROM candidates c WHERE c.document_id = p_document_id;  -- children cascade

    UPDATE extraction_runs r
       SET raw_llm_output = NULL,
           -- error messages may quote CV content; a failed run must keep a message (CHECK)
           error_message  = CASE WHEN r.error_message IS NOT NULL THEN '[purged]' END
     WHERE r.document_id = p_document_id;

    UPDATE cv_documents d
       SET status = 'purged',
           status_reason = format('%s (%s)', coalesce(nullif(btrim(p_reason), ''), 'erasure request'),
                                  to_char(now(), 'YYYY-MM-DD')),
           raw_text = NULL,
           file_name = '[purged]'
     WHERE d.id = p_document_id;

    RETURN QUERY SELECT p_document_id, now();
END
$$;

-- Documents past the retention period (2 years after reception, docs/PROJECT_SPEC.md §8),
-- to purge with purge_candidate(). Documents being processed are left alone.
CREATE VIEW v_retention_due AS
SELECT d.id AS document_id, d.received_at, d.status
FROM cv_documents d
WHERE d.received_at < now() - interval '2 years'
  AND d.status NOT IN ('purged', 'processing');

COMMIT;
