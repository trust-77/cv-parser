-- 001_init.sql — initial schema of cv_db
-- Data model: docs/DATA_MODEL.md · Decisions: docs/DECISIONS.md (ADR-007 → ADR-012)
-- Apply with: psql -v ON_ERROR_STOP=1 -f 001_init.sql

BEGIN;

-- ---------------------------------------------------------------------------
-- Migration bookkeeping (ADR-010): re-applying a migration fails on the PK.
-- ---------------------------------------------------------------------------
CREATE TABLE schema_migrations (
    version    text        PRIMARY KEY,
    applied_at timestamptz NOT NULL DEFAULT now()
);
INSERT INTO schema_migrations (version) VALUES ('001_init');

-- ---------------------------------------------------------------------------
-- Shared types and helpers
-- ---------------------------------------------------------------------------

-- Precision of a partial date (ADR-008). The date itself is stored as the first
-- day of the period: '2020' → 2020-01-01 (year), '2020-03' → 2020-03-01 (month).
CREATE DOMAIN date_precision AS text
    CHECK (VALUE IN ('year', 'month', 'day'));

-- Exclusive end of the period covered by a partial date:
-- ('2020-01-01', 'year') → 2021-01-01 ; ('2020-03-01', 'month') → 2020-04-01.
CREATE FUNCTION period_end_exclusive(d date, p date_precision)
RETURNS date
LANGUAGE sql IMMUTABLE STRICT
AS $$
    SELECT (d + CASE p
                    WHEN 'year'  THEN interval '1 year'
                    WHEN 'month' THEN interval '1 month'
                    ELSE              interval '1 day'
                END)::date
$$;

CREATE FUNCTION set_updated_at()
RETURNS trigger
LANGUAGE plpgsql
AS $$
BEGIN
    NEW.updated_at := now();
    RETURN NEW;
END
$$;

-- ---------------------------------------------------------------------------
-- Reference tables = closed taxonomies (ADR-007). Content: 002_reference_data.sql
-- ---------------------------------------------------------------------------
CREATE TABLE ref_profile_category (
    code       text     PRIMARY KEY,
    label_fr   text     NOT NULL,
    sort_order smallint NOT NULL DEFAULT 0
);

CREATE TABLE ref_skill_category (
    code       text     PRIMARY KEY,
    label_fr   text     NOT NULL,
    sort_order smallint NOT NULL DEFAULT 0
);

CREATE TABLE ref_language_level (
    code     text     PRIMARY KEY,
    label_fr text     NOT NULL,
    rank     smallint NOT NULL UNIQUE  -- A1=1 … native=7, allows "level >= B2" queries
);

CREATE TABLE ref_employment_type (
    code       text     PRIMARY KEY,
    label_fr   text     NOT NULL,
    sort_order smallint NOT NULL DEFAULT 0
);

-- ---------------------------------------------------------------------------
-- Pipeline: documents and extraction runs (ADR-009)
-- ---------------------------------------------------------------------------
CREATE TABLE cv_documents (
    id              bigint      GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    file_name       text        NOT NULL,
    file_sha256     text        NOT NULL UNIQUE CHECK (file_sha256 ~ '^[0-9a-f]{64}$'),
    file_size_bytes bigint      CHECK (file_size_bytes > 0),
    status          text        NOT NULL DEFAULT 'received'
                                CHECK (status IN ('received', 'processing', 'done', 'failed', 'needs_review',
                                                  'purged')),
    status_reason   text,
    raw_text        text,       -- text extracted from the PDF (deterministic, shared by all runs)
    last_execution_id text,     -- n8n execution that last touched the document (error workflow lookup)
    received_at     timestamptz NOT NULL DEFAULT now(),
    updated_at      timestamptz NOT NULL DEFAULT now(),
    -- "every failure ends in 'failed' with a message"
    CONSTRAINT cv_documents_reason_required
        CHECK (status NOT IN ('failed', 'needs_review', 'purged') OR status_reason IS NOT NULL),
    -- a purged document is a tombstone: only its hash remains (ADR-016)
    CONSTRAINT cv_documents_purged_is_empty
        CHECK (status <> 'purged' OR (raw_text IS NULL AND file_name = '[purged]'))
);
CREATE INDEX cv_documents_status_idx ON cv_documents (status);
CREATE INDEX cv_documents_last_execution_idx ON cv_documents (last_execution_id);

CREATE TRIGGER cv_documents_set_updated_at
    BEFORE UPDATE ON cv_documents
    FOR EACH ROW EXECUTE FUNCTION set_updated_at();

CREATE TABLE extraction_runs (
    id               bigint      GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    document_id      bigint      NOT NULL REFERENCES cv_documents (id) ON DELETE CASCADE,
    status           text        NOT NULL DEFAULT 'running'
                                 CHECK (status IN ('running', 'succeeded', 'failed')),
    llm_provider     text,
    llm_model        text        NOT NULL,
    prompt_version   text        NOT NULL,   -- e.g. 'extract_cv.v1'
    schema_version   text        NOT NULL,   -- e.g. '1.0.0' (cv_extraction.schema.json $id)
    n8n_execution_id text,
    raw_llm_output   jsonb,                  -- untouched LLM answer, for audit / reprocessing
    error_message    text,
    input_tokens     integer     CHECK (input_tokens >= 0),
    output_tokens    integer     CHECK (output_tokens >= 0),
    llm_duration_ms  integer     CHECK (llm_duration_ms >= 0),
    started_at       timestamptz NOT NULL DEFAULT now(),
    finished_at      timestamptz,
    duration_ms      integer GENERATED ALWAYS AS
                         ((EXTRACT(EPOCH FROM (finished_at - started_at)) * 1000)::integer) STORED,
    CONSTRAINT extraction_runs_finished_after_start
        CHECK (finished_at >= started_at),
    CONSTRAINT extraction_runs_finished_when_over
        CHECK ((status = 'running') = (finished_at IS NULL)),
    CONSTRAINT extraction_runs_error_required
        CHECK (status <> 'failed' OR error_message IS NOT NULL),
    -- target of the composite FK from candidates (run must belong to the same document)
    CONSTRAINT extraction_runs_id_document_uq UNIQUE (id, document_id)
);
CREATE INDEX extraction_runs_document_idx ON extraction_runs (document_id);
CREATE INDEX extraction_runs_execution_idx ON extraction_runs (n8n_execution_id);
-- At most one run in progress per document (protects against double triggering).
CREATE UNIQUE INDEX extraction_runs_one_running_uq
    ON extraction_runs (document_id) WHERE status = 'running';

-- ---------------------------------------------------------------------------
-- Business data: one candidate per CV document (v1)
-- ---------------------------------------------------------------------------
CREATE TABLE candidates (
    id                   bigint         GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    document_id          bigint         NOT NULL UNIQUE REFERENCES cv_documents (id) ON DELETE CASCADE,
    extraction_run_id    bigint         NOT NULL UNIQUE,
    first_name           text,
    last_name            text,
    headline             text,
    birth_date           date,
    birth_date_precision date_precision,
    city                 text,
    country              text,          -- as written
    country_code         text           CHECK (country_code ~ '^[A-Z]{2}$'),  -- ISO 3166-1 alpha-2
    email                text           CHECK (email ~ '^[^@\s]+@[^@\s]+$'),
    phone                text,
    linkedin_url         text,
    github_url           text,
    website_url          text,
    summary              text,
    profile_category     text           REFERENCES ref_profile_category (code),
    interests            text[]         NOT NULL DEFAULT '{}',
    created_at           timestamptz    NOT NULL DEFAULT now(),
    -- the run that produced this candidate must concern the same document
    CONSTRAINT candidates_run_same_document_fk
        FOREIGN KEY (extraction_run_id, document_id)
        REFERENCES extraction_runs (id, document_id),
    CONSTRAINT candidates_birth_date_precision_pair
        CHECK ((birth_date IS NULL) = (birth_date_precision IS NULL))
);
CREATE INDEX candidates_profile_category_idx ON candidates (profile_category);

CREATE TABLE educations (
    id                   bigint         GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    candidate_id         bigint         NOT NULL REFERENCES candidates (id) ON DELETE CASCADE,
    sort_order           smallint       NOT NULL CHECK (sort_order >= 0),
    degree               text,
    field_of_study       text,
    institution          text,
    city                 text,
    country              text,
    country_code         text           CHECK (country_code ~ '^[A-Z]{2}$'),
    period_raw           text,          -- as written, e.g. 'Juin 2023 – 2023'
    start_date           date,
    start_date_precision date_precision,
    end_date             date,
    end_date_precision   date_precision,
    is_current           boolean        NOT NULL DEFAULT false,
    CONSTRAINT educations_order_uq UNIQUE (candidate_id, sort_order),
    CONSTRAINT educations_not_empty CHECK (COALESCE(degree, institution) IS NOT NULL),
    CONSTRAINT educations_start_precision_pair CHECK ((start_date IS NULL) = (start_date_precision IS NULL)),
    CONSTRAINT educations_end_precision_pair   CHECK ((end_date IS NULL) = (end_date_precision IS NULL)),
    -- compares PERIODS, not first days: '2023-06' → '2023' is valid (ADR-008)
    CONSTRAINT educations_dates_order
        CHECK (period_end_exclusive(end_date, end_date_precision) > start_date)
    -- no "current ⇒ no end_date" rule: an ongoing education may have a planned end date
);

CREATE TABLE experiences (
    id                   bigint         GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    candidate_id         bigint         NOT NULL REFERENCES candidates (id) ON DELETE CASCADE,
    sort_order           smallint       NOT NULL CHECK (sort_order >= 0),
    job_title            text,
    company              text,
    employment_type_raw  text,          -- as written, e.g. 'CDI', 'Alternance'
    employment_type      text           REFERENCES ref_employment_type (code),
    city                 text,
    country              text,
    country_code         text           CHECK (country_code ~ '^[A-Z]{2}$'),
    period_raw           text,
    start_date           date,
    start_date_precision date_precision,
    end_date             date,
    end_date_precision   date_precision,
    is_current           boolean        NOT NULL DEFAULT false,
    description          text,
    technologies         text[]         NOT NULL DEFAULT '{}',  -- raw, as cited (ADR-012)
    CONSTRAINT experiences_order_uq UNIQUE (candidate_id, sort_order),
    CONSTRAINT experiences_not_empty CHECK (COALESCE(job_title, company) IS NOT NULL),
    CONSTRAINT experiences_start_precision_pair CHECK ((start_date IS NULL) = (start_date_precision IS NULL)),
    CONSTRAINT experiences_end_precision_pair   CHECK ((end_date IS NULL) = (end_date_precision IS NULL)),
    CONSTRAINT experiences_dates_order
        CHECK (period_end_exclusive(end_date, end_date_precision) > start_date),
    CONSTRAINT experiences_current_has_no_end CHECK (NOT is_current OR end_date IS NULL)
);

-- Skills: normalized catalogue + raw occurrence per candidate (ADR-012)
CREATE TABLE skills (
    id              bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    normalized_name text   NOT NULL UNIQUE
                           CHECK (normalized_name <> '' AND normalized_name = lower(btrim(normalized_name))),
    category        text    NOT NULL DEFAULT 'other' REFERENCES ref_skill_category (code),
    -- true = reviewed by a human; false = created automatically at ingestion, to review
    is_curated      boolean NOT NULL DEFAULT false
);

-- Alias dictionary used by the normalization step ('js', 'javascript es6' → 'javascript').
CREATE TABLE skill_aliases (
    alias    text   PRIMARY KEY CHECK (alias <> '' AND alias = lower(btrim(alias))),
    skill_id bigint NOT NULL REFERENCES skills (id) ON DELETE CASCADE
);
CREATE INDEX skill_aliases_skill_idx ON skill_aliases (skill_id);

CREATE TABLE candidate_skills (
    candidate_id bigint   NOT NULL REFERENCES candidates (id) ON DELETE CASCADE,
    skill_id     bigint   NOT NULL REFERENCES skills (id),
    raw_name     text     NOT NULL,       -- as written in the CV (first occurrence)
    sort_order   smallint NOT NULL CHECK (sort_order >= 0),
    PRIMARY KEY (candidate_id, skill_id)  -- 'JS' + 'JavaScript' in the same CV → one row
);
CREATE INDEX candidate_skills_skill_idx ON candidate_skills (skill_id);  -- "top skills"

CREATE TABLE candidate_languages (
    id            bigint   GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    candidate_id  bigint   NOT NULL REFERENCES candidates (id) ON DELETE CASCADE,
    sort_order    smallint NOT NULL CHECK (sort_order >= 0),
    name_raw      text     NOT NULL,
    language_code text     CHECK (language_code ~ '^[a-z]{2}$'),  -- ISO 639-1
    level_raw     text,
    level         text     REFERENCES ref_language_level (code),
    CONSTRAINT candidate_languages_order_uq UNIQUE (candidate_id, sort_order),
    CONSTRAINT candidate_languages_code_uq  UNIQUE (candidate_id, language_code)
);
CREATE INDEX candidate_languages_code_idx ON candidate_languages (language_code);

CREATE TABLE certifications (
    id                    bigint         GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    candidate_id          bigint         NOT NULL REFERENCES candidates (id) ON DELETE CASCADE,
    sort_order            smallint       NOT NULL CHECK (sort_order >= 0),
    name                  text           NOT NULL,
    issuer                text,
    issued_date           date,
    issued_date_precision date_precision,
    CONSTRAINT certifications_order_uq UNIQUE (candidate_id, sort_order),
    CONSTRAINT certifications_issued_precision_pair
        CHECK ((issued_date IS NULL) = (issued_date_precision IS NULL))
);

CREATE TABLE projects (
    id           bigint   GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    candidate_id bigint   NOT NULL REFERENCES candidates (id) ON DELETE CASCADE,
    sort_order   smallint NOT NULL CHECK (sort_order >= 0),
    name         text,
    description  text,
    technologies text[]   NOT NULL DEFAULT '{}',
    url          text,
    CONSTRAINT projects_order_uq UNIQUE (candidate_id, sort_order),
    CONSTRAINT projects_not_empty CHECK (COALESCE(name, description) IS NOT NULL)
);

-- ---------------------------------------------------------------------------
-- Computed indicators, never stored (ADR-011)
-- ---------------------------------------------------------------------------

-- Length in years (1 decimal) of a set of periods. Overlaps are already merged by the multirange.
CREATE FUNCTION multirange_years(m datemultirange)
RETURNS numeric
LANGUAGE sql IMMUTABLE STRICT
AS $$
    SELECT coalesce(round(sum(upper(r) - lower(r)) / 365.25, 1), 0)
    FROM unnest(m) AS r
$$;

-- Seniority (ADR-013) = length of the UNION of experience periods
-- (range_agg merges overlaps: two jobs held in parallel are not counted twice).
--   years_of_experience                  : internships excluded, apprenticeships INCLUDED
--   years_of_experience_incl_internships : everything
-- Both are NULL when the candidate has no dated experience at all (unknown ≠ zero);
-- 0 when the only dated experiences are internships.
-- Period rules: unknown start → ignored; ongoing → ends today; ended but unknown end → only its
-- start period (conservative); every period is capped at today.
CREATE VIEW v_candidate_experience AS
WITH periods AS (
    SELECT
        e.candidate_id,
        e.employment_type IS NOT DISTINCT FROM 'internship' AS is_internship,
        daterange(
            e.start_date,
            CASE
                WHEN e.is_current       THEN current_date
                WHEN e.end_date IS NULL THEN LEAST(period_end_exclusive(e.start_date, e.start_date_precision), current_date)
                ELSE                         LEAST(period_end_exclusive(e.end_date, e.end_date_precision), current_date)
            END) AS period
    FROM experiences e
    WHERE e.start_date IS NOT NULL
      AND e.start_date <= current_date
),
merged AS (
    SELECT
        candidate_id,
        range_agg(period) FILTER (WHERE NOT is_internship) AS professional,  -- NULL if only internships
        range_agg(period)                                  AS everything
    FROM periods
    GROUP BY candidate_id
)
SELECT
    c.id AS candidate_id,
    CASE WHEN m.candidate_id IS NOT NULL
         THEN coalesce(multirange_years(m.professional), 0)
    END AS years_of_experience,
    multirange_years(m.everything) AS years_of_experience_incl_internships
FROM candidates c
LEFT JOIN merged m ON m.candidate_id = c.id;

CREATE VIEW v_candidates AS
SELECT
    c.*,
    d.file_name,
    d.status AS document_status,
    -- age in whole years; approximate (±1) when only the birth year is known
    CASE WHEN c.birth_date IS NOT NULL
         THEN date_part('year', age(current_date, c.birth_date))::integer
    END AS age,
    x.years_of_experience,
    x.years_of_experience_incl_internships
FROM candidates c
JOIN cv_documents d            ON d.id = c.document_id
JOIN v_candidate_experience x  ON x.candidate_id = c.id;

COMMIT;
