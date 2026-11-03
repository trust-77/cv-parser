-- 002_reference_data.sql — content of the closed taxonomies (docs/TAXONOMIES.md)
-- Reference data is part of the schema (FKs depend on it), so it lives in a migration,
-- not in db/seeds/ (reserved for test/demo data).

BEGIN;

INSERT INTO schema_migrations (version) VALUES ('002_reference_data');

INSERT INTO ref_profile_category (code, label_fr, sort_order) VALUES
    ('backend',    'Backend',        1),
    ('frontend',   'Frontend',       2),
    ('fullstack',  'Fullstack',      3),
    ('mobile',     'Mobile',         4),
    ('data',       'Data',           5),
    ('devops',     'DevOps / Infra', 6),
    ('design',     'Design',         7),
    ('management', 'Management',     8),
    ('other',      'Autre',          9);

INSERT INTO ref_skill_category (code, label_fr, sort_order) VALUES
    ('programming_language', 'Langage de programmation', 1),
    ('framework',            'Framework / bibliothèque', 2),
    ('database',             'Base de données',          3),
    ('tool',                 'Outil',                    4),
    ('cloud',                'Cloud',                    5),
    ('methodology',          'Méthodologie',             6),
    ('soft_skill',           'Savoir-être',              7),
    ('other',                'Autre',                    8);

INSERT INTO ref_language_level (code, label_fr, rank) VALUES
    ('A1',     'Débutant',             1),
    ('A2',     'Élémentaire',          2),
    ('B1',     'Intermédiaire',        3),
    ('B2',     'Intermédiaire avancé', 4),
    ('C1',     'Avancé',               5),
    ('C2',     'Maîtrise',             6),
    ('native', 'Langue maternelle',    7);

INSERT INTO ref_employment_type (code, label_fr, sort_order) VALUES
    ('full_time',      'Temps plein',   1),
    ('part_time',      'Temps partiel', 2),
    ('internship',     'Stage',         3),
    ('apprenticeship', 'Alternance',    4),
    ('freelance',      'Freelance',     5),
    ('other',          'Autre',         6);

-- Curated starter catalogue of skills + aliases used by ingest_cv() to normalize raw names.
-- Unknown skills are created at ingestion with is_curated = false and reviewed later (step 6).
-- Keys are already normalized: lowercase, trimmed, single spaces (see normalize_skill_name()).
INSERT INTO skills (normalized_name, category, is_curated)
SELECT name, category, true
FROM (VALUES
    ('python', 'programming_language'), ('javascript', 'programming_language'),
    ('typescript', 'programming_language'), ('java', 'programming_language'),
    ('c#', 'programming_language'), ('c++', 'programming_language'), ('php', 'programming_language'),
    ('go', 'programming_language'), ('kotlin', 'programming_language'), ('swift', 'programming_language'),
    ('sql', 'programming_language'), ('html', 'programming_language'), ('css', 'programming_language'),
    ('react', 'framework'), ('angular', 'framework'), ('vue.js', 'framework'), ('next.js', 'framework'),
    ('node.js', 'framework'), ('express', 'framework'), ('django', 'framework'), ('fastapi', 'framework'),
    ('flask', 'framework'), ('spring boot', 'framework'), ('laravel', 'framework'),
    ('postgresql', 'database'), ('mysql', 'database'), ('mongodb', 'database'), ('redis', 'database'),
    ('sqlite', 'database'), ('oracle database', 'database'), ('sql server', 'database'),
    ('git', 'tool'), ('docker', 'tool'), ('kubernetes', 'tool'), ('linux', 'tool'), ('jira', 'tool'),
    ('figma', 'tool'), ('n8n', 'tool'),
    ('aws', 'cloud'), ('azure', 'cloud'), ('google cloud', 'cloud'),
    ('scrum', 'methodology'), ('agile', 'methodology'), ('merise', 'methodology'), ('uml', 'methodology')
) AS v(name, category);

INSERT INTO skill_aliases (alias, skill_id)
SELECT v.alias, s.id
FROM (VALUES
    ('js', 'javascript'), ('javascript es6', 'javascript'), ('es6', 'javascript'), ('ecmascript', 'javascript'),
    ('ts', 'typescript'), ('csharp', 'c#'), ('c sharp', 'c#'), ('cpp', 'c++'), ('golang', 'go'),
    ('html5', 'html'), ('css3', 'css'),
    ('react.js', 'react'), ('reactjs', 'react'), ('angularjs', 'angular'), ('vue', 'vue.js'), ('vuejs', 'vue.js'),
    ('nextjs', 'next.js'), ('node', 'node.js'), ('nodejs', 'node.js'), ('express.js', 'express'),
    ('expressjs', 'express'), ('spring', 'spring boot'), ('springboot', 'spring boot'),
    ('postgres', 'postgresql'), ('pgsql', 'postgresql'), ('mongo', 'mongodb'), ('oracle', 'oracle database'),
    ('mssql', 'sql server'), ('microsoft sql server', 'sql server'), ('k8s', 'kubernetes'),
    ('amazon web services', 'aws'), ('microsoft azure', 'azure'), ('gcp', 'google cloud'),
    ('google cloud platform', 'google cloud'), ('méthodes agiles', 'agile'), ('agilité', 'agile')
) AS v(alias, normalized_name)
JOIN skills s ON s.normalized_name = v.normalized_name;

COMMIT;
