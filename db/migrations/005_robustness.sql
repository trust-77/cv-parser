-- 005_robustness.sql — step 5 (ADR-023)
--   * register_document: a document stuck in 'processing' for 30 min (n8n crashed) can be retried
--   * mark_failed: also returns the file name, so that the error workflow can move the file
-- First migration written after the database was initialized: it runs as the owner (ADR-015).
-- Apply with scripts/migrate.sh.

BEGIN;

SET LOCAL ROLE cv_owner;

INSERT INTO schema_migrations (version) VALUES ('005_robustness');

-- ---------------------------------------------------------------------------
-- register_document: same signature → CREATE OR REPLACE keeps owner and grants
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION register_document(p_file_name text, p_sha256 text, p_size_bytes bigint,
                                             p_execution_id text)
RETURNS TABLE (document_id bigint, outcome text)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp  -- pg_temp LAST: no hijacking by temp objects
AS $$
#variable_conflict use_column
DECLARE
    -- far above a normal processing time (~5 s), below "someone is waiting for it"
    c_stale_after constant interval := interval '30 minutes';
BEGIN
    -- A document still 'processing' long after its last update was abandoned (crash, restart):
    -- close its orphan run, so that the retry below can open a new one.
    UPDATE extraction_runs r
       SET status = 'failed',
           error_message = format('stale: processing interrupted, no update for more than %s', c_stale_after),
           finished_at = clock_timestamp()
      FROM cv_documents d
     WHERE d.id = r.document_id
       AND d.file_sha256 = lower(p_sha256)
       AND d.status = 'processing'
       AND d.updated_at < now() - c_stale_after
       AND r.status = 'running';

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
           OR (d.status = 'processing' AND d.updated_at < now() - c_stale_after)
    RETURNING d.id, CASE WHEN d.xmax = 0 THEN 'new' ELSE 'retry' END;

    IF NOT FOUND THEN
        RETURN QUERY
        SELECT d.id, CASE WHEN d.status = 'purged' THEN 'purged' ELSE 'duplicate' END
        FROM cv_documents d
        WHERE d.file_sha256 = lower(p_sha256);
    END IF;
END
$$;

-- ---------------------------------------------------------------------------
-- mark_failed: the RETURN TYPE changes → CREATE OR REPLACE is refused, DROP + CREATE is required,
-- and the GRANT must be given again (DROP removes it). REVOKE from PUBLIC is automatic here:
-- default privileges of cv_owner (004_roles.sql).
-- ---------------------------------------------------------------------------
DROP FUNCTION mark_failed(text, text, jsonb, jsonb);

-- Marks the document of an n8n execution as failed, with its running run (if any).
-- Returns (document_id, file_name), or NO ROW if the execution had not registered a document
-- (error before register_document) or the document is no longer processing.
-- The raw LLM output can be passed to keep it for audit (it was rolled back with ingest_cv).
CREATE FUNCTION mark_failed(p_execution_id text, p_reason text, p_raw_output jsonb DEFAULT NULL,
                            p_metrics jsonb DEFAULT NULL)
RETURNS TABLE (document_id bigint, file_name text)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp  -- pg_temp LAST: no hijacking by temp objects
AS $$
#variable_conflict use_column
DECLARE
    v_doc_id    bigint;
    v_file_name text;
    v_reason    text := coalesce(nullif(btrim(p_reason), ''), 'unknown error');
BEGIN
    SELECT d.id, d.file_name INTO v_doc_id, v_file_name
      FROM cv_documents d
     WHERE d.last_execution_id = p_execution_id AND d.status = 'processing'
       FOR UPDATE;
    IF NOT FOUND THEN
        RETURN;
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

    RETURN QUERY SELECT v_doc_id, v_file_name;
END
$$;

GRANT EXECUTE ON FUNCTION mark_failed(text, text, jsonb, jsonb) TO cv_ingest;

COMMIT;
