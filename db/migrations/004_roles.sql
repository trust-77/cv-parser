-- 004_roles.sql — least-privilege roles (ADR-015)
--
--   cv_owner  : owns every object; runs the migrations; only role allowed to purge personal data
--   cv_ingest : n8n. EXECUTE on the 4 pipeline functions, NO direct access to any table
--   cv_api    : FastAPI. SELECT only, without the raw columns (full CV text, raw LLM output)
--
-- These are group roles (NOLOGIN, no password). Login users are created at step 3 from .env,
-- e.g. CREATE ROLE n8n_writer LOGIN PASSWORD '…' IN ROLE cv_ingest; secrets never go into Git.
-- From now on, migrations run as the owner: start them with SET ROLE cv_owner;

BEGIN;

INSERT INTO schema_migrations (version) VALUES ('004_roles');

-- Roles are cluster-wide (shared with n8n_db): create them only if missing.
DO $$
DECLARE
    v_role text;
BEGIN
    FOREACH v_role IN ARRAY ARRAY['cv_owner', 'cv_ingest', 'cv_api'] LOOP
        IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = v_role) THEN
            EXECUTE format('CREATE ROLE %I NOLOGIN', v_role);
        END IF;
    END LOOP;
END
$$;

-- ---------------------------------------------------------------------------
-- 1. Close the defaults: PUBLIC can connect, use the schema and EXECUTE every function
-- ---------------------------------------------------------------------------
DO $$
BEGIN
    EXECUTE format('REVOKE ALL ON DATABASE %I FROM PUBLIC', current_database());
    EXECUTE format('GRANT CONNECT ON DATABASE %I TO cv_owner, cv_ingest, cv_api', current_database());
END
$$;

REVOKE ALL ON SCHEMA public FROM PUBLIC;
GRANT USAGE, CREATE ON SCHEMA public TO cv_owner;
GRANT USAGE ON SCHEMA public TO cv_ingest, cv_api;

REVOKE EXECUTE ON ALL FUNCTIONS IN SCHEMA public FROM PUBLIC;
-- …and for the functions that future migrations (run as cv_owner) will create.
-- (A default privilege can only be REVOKED from PUBLIC globally, not "IN SCHEMA".)
ALTER DEFAULT PRIVILEGES FOR ROLE cv_owner REVOKE EXECUTE ON FUNCTIONS FROM PUBLIC;
-- No default SELECT for cv_api on future tables: every new table is granted explicitly,
-- so that a new sensitive column is never exposed by accident.

-- ---------------------------------------------------------------------------
-- 2. Ownership: everything created so far (by the superuser) now belongs to cv_owner.
--    SECURITY DEFINER functions will therefore run as cv_owner, not as a superuser.
-- ---------------------------------------------------------------------------
DO $$
DECLARE
    r record;
BEGIN
    -- tables and views (identity sequences follow their table)
    FOR r IN
        SELECT c.relname, CASE c.relkind WHEN 'r' THEN 'TABLE' WHEN 'v' THEN 'VIEW' END AS kind
        FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace
        WHERE n.nspname = 'public' AND c.relkind IN ('r', 'v')
    LOOP
        EXECUTE format('ALTER %s %I OWNER TO cv_owner', r.kind, r.relname);
    END LOOP;
    -- functions
    FOR r IN
        SELECT p.oid::regprocedure AS signature
        FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
        WHERE n.nspname = 'public'
    LOOP
        EXECUTE format('ALTER FUNCTION %s OWNER TO cv_owner', r.signature);
    END LOOP;
END
$$;
ALTER DOMAIN date_precision OWNER TO cv_owner;

-- ---------------------------------------------------------------------------
-- 3. cv_ingest (n8n): the pipeline API only. Helpers (ingest_text, resolve_skill…) and
--    purge_candidate are NOT granted: the SECURITY DEFINER functions call them as cv_owner.
-- ---------------------------------------------------------------------------
GRANT EXECUTE ON FUNCTION
    register_document(text, text, bigint, text),
    start_extraction(bigint, text, text, text, text, text, text, integer),
    ingest_cv(bigint, jsonb, jsonb),
    mark_failed(text, text, jsonb, jsonb)
TO cv_ingest;

-- ---------------------------------------------------------------------------
-- 4. cv_api (FastAPI, read-only)
-- ---------------------------------------------------------------------------
GRANT SELECT ON
    candidates, educations, experiences, candidate_skills, skills, skill_aliases,
    candidate_languages, certifications, projects,
    ref_profile_category, ref_skill_category, ref_language_level, ref_employment_type,
    v_candidates, v_candidate_experience
TO cv_api;

-- Column-level grants: no raw_text (full CV text), no raw_llm_output.
-- Consequence: the API must list its columns, "SELECT *" on these two tables is refused.
GRANT SELECT (id, file_name, file_sha256, file_size_bytes, status, status_reason, last_execution_id,
              received_at, updated_at)
    ON cv_documents TO cv_api;
GRANT SELECT (id, document_id, status, llm_provider, llm_model, prompt_version, schema_version,
              n8n_execution_id, error_message, input_tokens, output_tokens, llm_duration_ms,
              started_at, finished_at, duration_ms)
    ON extraction_runs TO cv_api;

-- Functions used INSIDE the views are checked against the caller, not the view owner.
GRANT EXECUTE ON FUNCTION period_end_exclusive(date, date_precision), multirange_years(datemultirange)
TO cv_api;

COMMIT;
