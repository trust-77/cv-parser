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

COMMIT;
