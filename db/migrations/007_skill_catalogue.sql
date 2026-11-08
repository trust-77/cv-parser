-- 007_skill_catalogue.sql — step 6 (ADR-025): curation of the skills revealed by the test set
-- Source: tests/fixtures/expected/*.json (fictitious CVs only). A skill already created at ingestion
-- (is_curated = false, category chosen by the LLM) becomes curated with the reviewed category.
-- The category stored for a curated skill wins over the one the LLM gives in later CVs (resolve_skill).
-- Runs as the owner (ADR-015). Apply with scripts/migrate.sh, then replay_extraction() to re-apply.

BEGIN;

SET LOCAL ROLE cv_owner;

INSERT INTO schema_migrations (version) VALUES ('007_skill_catalogue');

INSERT INTO skills AS s (normalized_name, category, is_curated)
SELECT name, category, true
FROM (VALUES
    ('bash', 'programming_language'), ('dart', 'programming_language'), ('r', 'programming_language'),
    ('flutter', 'framework'), ('pandas', 'framework'),
    ('firebase', 'cloud'),
    ('excel', 'tool'), ('word', 'tool'), ('power bi', 'tool'), ('ms project', 'tool'), ('sage', 'tool'),
    ('photoshop', 'tool'), ('illustrator', 'tool'), ('adobe xd', 'tool'),
    ('terraform', 'tool'), ('prometheus', 'tool'),
    ('ci/cd', 'methodology'), ('design system', 'methodology'), ('prototypage', 'methodology'),
    ('gestion de projet', 'methodology'), ('prince2', 'methodology'),
    ('communication', 'soft_skill'), ('leadership', 'soft_skill'), ('rigueur', 'soft_skill'),
    ('comptabilité', 'other'), ('paie', 'other')
) AS v(name, category)
ON CONFLICT (normalized_name) DO UPDATE
    SET category = EXCLUDED.category, is_curated = true;

INSERT INTO skill_aliases (alias, skill_id)
SELECT v.alias, s.id
FROM (VALUES
    ('shell', 'bash'), ('microsoft excel', 'excel'), ('ms excel', 'excel'), ('microsoft word', 'word'),
    ('ms word', 'word'), ('powerbi', 'power bi'), ('microsoft power bi', 'power bi'),
    ('microsoft project', 'ms project'), ('adobe photoshop', 'photoshop'), ('adobe illustrator', 'illustrator'),
    ('xd', 'adobe xd'), ('ci / cd', 'ci/cd'), ('cicd', 'ci/cd'), ('intégration continue', 'ci/cd'),
    ('prince 2', 'prince2'), ('prototyping', 'prototypage'), ('project management', 'gestion de projet')
) AS v(alias, normalized_name)
JOIN skills s ON s.normalized_name = v.normalized_name;

COMMIT;
