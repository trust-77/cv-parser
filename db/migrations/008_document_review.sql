-- 008_document_review.sql — step 8d (ADR-038): the dashboard handles the CVs "to review"
--   * approve_document : needs_review → done (a human checked the extraction); the reasons are kept
--   * delete_document  : definitive deletion of a processed document and of everything derived from it
-- Both are SECURITY DEFINER and granted to cv_api: the API can run THESE two writes, never write a table.
-- Errors: CV404 unknown document, CV409 action not allowed in the document's status.
-- Runs as the owner (ADR-015). Apply with scripts/migrate.sh.

BEGIN;

SET LOCAL ROLE cv_owner;

INSERT INTO schema_migrations (version) VALUES ('008_document_review');

ALTER TABLE cv_documents ADD COLUMN reviewed_at timestamptz;
COMMENT ON COLUMN cv_documents.reviewed_at IS
    'set by approve_document(): when a human validated this needs_review document (status_reason keeps what was checked)';

CREATE FUNCTION approve_document(p_document_id bigint)
RETURNS TABLE (document_id bigint, status text, reviewed_at timestamptz)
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
        RAISE EXCEPTION 'document % not found', p_document_id USING ERRCODE = 'CV404';
    END IF;
    IF v_status <> 'needs_review' THEN
        RAISE EXCEPTION 'document % is %, only a needs_review document can be approved', p_document_id, v_status
            USING ERRCODE = 'CV409';
    END IF;
    RETURN QUERY
    UPDATE cv_documents d SET status = 'done', reviewed_at = now()
     WHERE d.id = p_document_id
    RETURNING d.id, d.status, d.reviewed_at;
END
$$;

-- Deletes the document row; the extraction runs, the candidate and its children follow (ON DELETE CASCADE).
-- No tombstone (unlike purge_candidate, ADR-016): the same file dropped again is processed as a new CV.
-- Returns the file name: the caller deletes the PDF, data/processed/<document_id>_<file_name>.
CREATE FUNCTION delete_document(p_document_id bigint)
RETURNS TABLE (document_id bigint, file_name text, status text)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, pg_temp
AS $$
#variable_conflict use_column
DECLARE
    v_status text;
BEGIN
    SELECT d.status INTO v_status FROM cv_documents d WHERE d.id = p_document_id FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'document % not found', p_document_id USING ERRCODE = 'CV404';
    END IF;
    IF v_status NOT IN ('done', 'needs_review') THEN
        RAISE EXCEPTION 'document % is %, only a processed document (done or needs_review) can be deleted',
            p_document_id, v_status USING ERRCODE = 'CV409';
    END IF;
    RETURN QUERY
    DELETE FROM cv_documents d WHERE d.id = p_document_id
    RETURNING d.id, d.file_name, d.status;
END
$$;

GRANT EXECUTE ON FUNCTION approve_document(bigint), delete_document(bigint) TO cv_api;
GRANT SELECT (reviewed_at) ON cv_documents TO cv_api;

COMMIT;
