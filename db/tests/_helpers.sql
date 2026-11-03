-- Shared test helpers, included with \ir by each test file (files starting with '_' are not run directly).
-- Failures are collected instead of stopping at the first one; pg_temp.finish() reports them all.
-- Must be included after BEGIN: everything here is rolled back with the test transaction.

CREATE TEMP TABLE test_results (label text, passed boolean, detail text) ON COMMIT DROP;

-- Records a boolean check.
CREATE FUNCTION pg_temp.ok(label text, condition boolean, detail text DEFAULT NULL)
RETURNS void LANGUAGE plpgsql AS $$
BEGIN
    INSERT INTO test_results VALUES (label, coalesce(condition, false), detail);
    IF coalesce(condition, false) THEN
        RAISE NOTICE 'OK   %', label;
    ELSE
        RAISE NOTICE 'FAIL % %', label, coalesce('→ ' || detail, '');
    END IF;
END $$;

-- The statement must raise the expected SQLSTATE. If it is accepted, its effects are undone.
CREATE FUNCTION pg_temp.expect_error(label text, stmt text, expected_state text)
RETURNS void LANGUAGE plpgsql AS $$
BEGIN
    BEGIN
        EXECUTE stmt;
        RAISE EXCEPTION 'statement accepted' USING ERRCODE = 'P0099';  -- rolls back the statement
    EXCEPTION WHEN OTHERS THEN
        IF SQLSTATE = 'P0099' THEN
            PERFORM pg_temp.ok('(rejected) ' || label, false, 'accepted, expected ' || expected_state);
        ELSE
            PERFORM pg_temp.ok('(rejected) ' || label, SQLSTATE = expected_state,
                               format('got %s (%s), expected %s', SQLSTATE, SQLERRM, expected_state));
        END IF;
    END;
END $$;

-- The statement must succeed (its effects are kept).
CREATE FUNCTION pg_temp.expect_success(label text, stmt text)
RETURNS void LANGUAGE plpgsql AS $$
BEGIN
    BEGIN
        EXECUTE stmt;
        PERFORM pg_temp.ok('(accepted) ' || label, true);
    EXCEPTION WHEN OTHERS THEN
        PERFORM pg_temp.ok('(accepted) ' || label, false, format('%s: %s', SQLSTATE, SQLERRM));
    END;
END $$;

-- Raises if any check failed (makes psql, hence check_db.sh, exit non-zero).
CREATE FUNCTION pg_temp.finish()
RETURNS void LANGUAGE plpgsql AS $$
DECLARE
    n_failed integer;
    n_total  integer;
BEGIN
    SELECT count(*) FILTER (WHERE NOT passed), count(*) INTO n_failed, n_total FROM test_results;
    IF n_failed > 0 THEN
        RAISE EXCEPTION '% / % checks FAILED', n_failed, n_total;
    END IF;
    RAISE NOTICE 'PASS all % checks', n_total;
END $$;

-- Creates document + succeeded run + empty candidate; returns the candidate id.
CREATE FUNCTION pg_temp.new_candidate(label text)
RETURNS bigint LANGUAGE plpgsql AS $$
DECLARE
    v_doc bigint;
    v_run bigint;
    v_cand bigint;
BEGIN
    INSERT INTO cv_documents (file_name, file_sha256, status)
    VALUES (label || '.pdf', encode(sha256(convert_to(label, 'UTF8')), 'hex'), 'processing')
    RETURNING id INTO v_doc;
    INSERT INTO extraction_runs (document_id, llm_model, prompt_version, schema_version, status, finished_at)
    VALUES (v_doc, 'fake-model', 'extract_cv.v1', '1.0.0', 'succeeded', now())
    RETURNING id INTO v_run;
    INSERT INTO candidates (document_id, extraction_run_id, first_name)
    VALUES (v_doc, v_run, label)
    RETURNING id INTO v_cand;
    RETURN v_cand;
END $$;

-- SHA-256 hex of a label (fake file hash for tests).
CREATE FUNCTION pg_temp.sha(label text)
RETURNS text LANGUAGE sql IMMUTABLE AS $$
    SELECT encode(sha256(convert_to(label, 'UTF8')), 'hex')
$$;

-- register_document + start_extraction for a fake file; returns the running run id.
-- The n8n execution id is 'exec-<label>'.
CREATE FUNCTION pg_temp.new_run(label text)
RETURNS bigint LANGUAGE plpgsql AS $$
DECLARE
    v_doc bigint;
    v_run bigint;
BEGIN
    SELECT document_id INTO v_doc
    FROM register_document(label || '.pdf', pg_temp.sha(label), 1000, 'exec-' || label);
    SELECT run_id INTO v_run
    FROM start_extraction(v_doc, repeat('texte de CV ', 50), 'test', 'fake-model', 'extract_cv.v1', '1.1.0',
                          'exec-' || label);
    RETURN v_run;
END $$;

-- Document id of a test label.
CREATE FUNCTION pg_temp.doc(label text)
RETURNS bigint LANGUAGE sql STABLE AS $$
    SELECT id FROM cv_documents WHERE file_sha256 = pg_temp.sha(label)
$$;

-- Same as expect_error / expect_success, but the statement runs as another role.
-- SET LOCAL ROLE happens inside the sub-block: when the block is rolled back, the role is restored.
CREATE FUNCTION pg_temp.expect_error_as(p_role text, label text, stmt text, expected_state text)
RETURNS void LANGUAGE plpgsql AS $$
BEGIN
    BEGIN
        EXECUTE format('SET LOCAL ROLE %I', p_role);
        EXECUTE stmt;
        RAISE EXCEPTION 'statement accepted' USING ERRCODE = 'P0099';
    EXCEPTION WHEN OTHERS THEN
        IF SQLSTATE = 'P0099' THEN
            PERFORM pg_temp.ok(format('(%s denied) %s', p_role, label), false, 'accepted, expected ' || expected_state);
        ELSE
            PERFORM pg_temp.ok(format('(%s denied) %s', p_role, label), SQLSTATE = expected_state,
                               format('got %s (%s), expected %s', SQLSTATE, SQLERRM, expected_state));
        END IF;
    END;
END $$;

CREATE FUNCTION pg_temp.expect_success_as(p_role text, label text, stmt text)
RETURNS void LANGUAGE plpgsql AS $$
BEGIN
    BEGIN
        EXECUTE format('SET LOCAL ROLE %I', p_role);
        EXECUTE stmt;
        RESET ROLE;
        PERFORM pg_temp.ok(format('(%s allowed) %s', p_role, label), true);
    EXCEPTION WHEN OTHERS THEN
        PERFORM pg_temp.ok(format('(%s allowed) %s', p_role, label), false, format('%s: %s', SQLSTATE, SQLERRM));
    END;
END $$;
