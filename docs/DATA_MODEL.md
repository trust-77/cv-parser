# Modèle de données — `cv_db`

Source de vérité : `db/migrations/`. Ce document explique le **pourquoi** et donne la vue d'ensemble.
Vérification : `scripts/check_db.sh` (applique les migrations sur un PostgreSQL jetable et lance `db/tests/` :
schéma, ingestion, rôles, puis les CV de test de bout en bout).

## 1. MCD — les entités et leurs règles de gestion

```
DOCUMENT_CV (1,1) ──── subit ────(0,n) TENTATIVE_EXTRACTION
DOCUMENT_CV (0,1) ──── décrit ───(1,1) CANDIDAT                 un CV = un candidat (v1)
TENTATIVE   (0,1) ──── produit ──(1,1) CANDIDAT                 le candidat vient d'UNE tentative réussie
CANDIDAT    (0,n) ──── a suivi ──(1,1) FORMATION
CANDIDAT    (0,n) ──── a occupé ─(1,1) EXPÉRIENCE
CANDIDAT    (0,n) ──── parle ────(1,1) LANGUE_PARLÉE
CANDIDAT    (0,n) ──── détient ──(1,1) CERTIFICATION
CANDIDAT    (0,n) ──── a réalisé ─(1,1) PROJET
CANDIDAT    (0,n) ──── maîtrise ─(0,n) COMPÉTENCE   [nom_brut]   association porteuse de données
COMPÉTENCE  (0,n) ──── est connue sous ─(1,1) ALIAS
```

Règles de gestion principales :

- **RG1** — Un fichier (identifié par son SHA-256) n'est enregistré qu'une fois.
- **RG2** — Un document peut subir plusieurs tentatives d'extraction (retraitement), mais une seule à la fois.
- **RG3** — Le candidat est rattaché à la tentative qui l'a produit, et cette tentative concerne **le même** document.
- **RG4** — Une compétence existe une seule fois dans le catalogue (nom normalisé) ; chaque candidat
  la cite sous son nom brut.
- **RG5** — Les valeurs de catégorie, de niveau et de type de contrat appartiennent à des taxonomies fermées.
- **RG6** — Supprimer un document supprime toutes les données personnelles qui en dérivent (droit à l'effacement).
- **RG7** — L'âge et les années d'expérience ne sont jamais stockés : ils sont calculés.
- **RG8** — Une purge ne laisse que le hash du fichier : le même PDF ne peut plus jamais être réingéré.
- **RG9** — Une valeur brute (période, type de contrat, pays, niveau de langue) est conservée à côté de sa valeur
  normalisée.

## 2. MLD — schéma relationnel

```mermaid
erDiagram
    cv_documents ||--o{ extraction_runs : "has attempts"
    cv_documents ||--o| candidates : "describes"
    extraction_runs ||--o| candidates : "produced"
    candidates ||--o{ educations : ""
    candidates ||--o{ experiences : ""
    candidates ||--o{ candidate_languages : ""
    candidates ||--o{ certifications : ""
    candidates ||--o{ projects : ""
    candidates ||--o{ candidate_skills : ""
    skills ||--o{ candidate_skills : ""
    skills ||--o{ skill_aliases : ""
    ref_profile_category ||--o{ candidates : ""
    ref_employment_type ||--o{ experiences : ""
    ref_language_level ||--o{ candidate_languages : ""
    ref_skill_category ||--o{ skills : ""

    cv_documents {
        bigint id PK
        text file_sha256 UK
        text file_name
        text status "received|processing|done|failed|needs_review|purged"
        text status_reason "required if failed/needs_review/purged"
        text raw_text "hidden from cv_api"
        text last_execution_id "n8n execution, indexed"
        timestamptz reviewed_at "human approval of a needs_review (008)"
    }
    extraction_runs {
        bigint id PK
        bigint document_id FK
        text status "running|succeeded|failed"
        text llm_model
        text prompt_version
        text schema_version
        text n8n_execution_id "indexed"
        bigint replay_of_run_id FK "replay: LLM run re-used (006)"
        jsonb raw_llm_output "hidden from cv_api"
        int duration_ms "generated"
    }
    candidates {
        bigint id PK
        bigint document_id FK,UK
        bigint extraction_run_id FK,UK "composite FK with document_id"
        text first_name
        text last_name
        date birth_date
        text country "as written"
        text country_code "ISO 3166-1 alpha-2"
        text profile_category FK
        text_array interests
    }
    experiences {
        bigint id PK
        bigint candidate_id FK
        smallint sort_order
        text employment_type_raw
        text employment_type FK
        text period_raw
        text country_code
        date start_date
        text start_date_precision
        date end_date
        bool is_current
        text_array technologies
    }
    skills {
        bigint id PK
        text normalized_name UK
        text category FK
        bool is_curated
    }
    candidate_skills {
        bigint candidate_id PK,FK
        bigint skill_id PK,FK
        text raw_name
    }
    candidate_languages {
        bigint id PK
        bigint candidate_id FK
        text language_code "ISO 639-1"
        text level_raw
        text level FK
    }
```

(Colonnes complètes : voir `db/migrations/001_init.sql`.)

## 3. Choix de modélisation expliqués

| Choix | Pourquoi |
|---|---|
| `cv_documents` ≠ `candidates` | Le document existe **avant** l'extraction (statut `received`) et même si elle échoue. Le candidat n'existe que si elle réussit. |
| Table `extraction_runs` | Traçabilité par tentative (modèle, version de prompt, sortie brute, durée, tokens). Permet de comparer prompt v1 et v2 sur le même CV (ADR-009). |
| FK composite `(extraction_run_id, document_id)` | Garantit **en base** la RG3 : impossible de rattacher un candidat à la tentative d'un autre CV. |
| Index unique partiel `WHERE status = 'running'` | RG2 : une seule tentative en cours par document, même si n8n déclenche deux fois. |
| `CHECK` sur `status_reason` / `error_message` | « Tout échec a un message » est imposé par la base, pas seulement par le workflow. |
| Dates partielles = `date` + `*_precision` | « 2020 » ≠ « 2020-01-01 ». La précision évite de transformer une approximation en fausse certitude (ADR-008). |
| Ordre des dates comparé sur les **périodes** | `CHECK (period_end_exclusive(end_date, end_date_precision) > start_date)` : « Juin 2023 – 2023 » est valide, car l'année 2023 se termine après juin. |
| Formation en cours **avec** date de fin | La date de fin d'une formation en cours est la fin prévue. La règle « en cours ⇒ pas de date de fin » ne vaut que pour les expériences. |
| Valeurs brutes à côté des valeurs normalisées | `period_raw`, `employment_type_raw`, `country`/`country_code`, `level_raw`/`level` : la normalisation reste vérifiable et rejouable (RG9). |
| `skills.is_curated` | Une compétence inconnue est créée automatiquement (`false`) : rien n'est perdu, et le catalogue se relit ensuite (étape 6). |
| `sort_order` + `UNIQUE (candidate_id, sort_order)` | Conserve l'ordre du CV (souvent antéchronologique) sans dépendre de l'ordre d'insertion. |
| `skills` + `candidate_skills` (N-N) | Le « top compétences » compte des compétences **normalisées**, et on garde le nom brut pour l'audit (ADR-012). |
| `technologies`, `interests` en `text[]` | Listes libres sans cycle de vie propre ni requêtes d'agrégation prévues en v1. Une table serait de la sur-normalisation. |
| Langue : `language_code` ISO 639-1 | Une norme fermée existante : « Anglais », « English » et « anglais » donnent tous `en`. |
| `ON DELETE CASCADE` depuis `cv_documents` | RG6 : une seule requête efface une personne. Le catalogue `skills` (non personnel) est conservé. |
| Âge et ancienneté en **vues** | RG7 : une valeur stockée devient fausse avec le temps (ADR-011). |

## 4. Vues

- **`v_candidate_experience`** (ADR-013) : longueur de l'**union** des périodes (`range_agg` fusionne les
  chevauchements), plafonnée à aujourd'hui.
  - `years_of_experience` : stages exclus, alternance incluse ;
  - `years_of_experience_incl_internships` : tout ;
  - les deux valent `NULL` sans aucune expérience datée (inconnu ≠ 0).
- **`v_candidates`** : candidat + statut du document + `age` + les deux indicateurs d'ancienneté.
  L'âge est approximatif (±1 an) si seule l'année de naissance est connue.
- **`v_retention_due`** (admin) : documents reçus depuis plus de 2 ans, à purger.

## 5. API d'écriture (`003_ingest.sql`, ADR-014)

n8n n'écrit **jamais** directement dans les tables. Il appelle 4 fonctions `SECURITY DEFINER` :
`register_document` → `start_extraction` → `ingest_cv`, et `mark_failed` en cas d'erreur. Leur enchaînement est
détaillé dans `docs/WORKFLOW.md`. `purge_candidate` (ADR-016) est réservée à l'administrateur.

`ingest_cv` est l'endroit où l'on **normalise** (dates partielles, alias de compétences, codes, taxonomies) et où
l'on **contrôle** (valeur invalide → `NULL` + raison ; contrôles qualité ; warnings du LLM). Toute raison donne
`needs_review`, aucune donne `done`. Une erreur de structure lève `CV001` et annule tout.
Depuis `006` (ADR-024), tout texte est stocké sur une ligne et les URL sans espace.

**Traitement manuel** (`008`, ADR-038) : `approve_document` (`needs_review` → `done`, `reviewed_at`) et
`delete_document` (suppression définitive d'un document traité et de tout ce qui en dérive), exécutables par `cv_api`.

**Rejeu** (`replay_extraction(document_id)`, administrateur seulement) : réapplique la normalisation actuelle à
la dernière sortie LLM stockée, sans appel au LLM. Il sert après une nouvelle règle de normalisation ou un
enrichissement du catalogue. Le nouveau run pointe vers le run LLM d'origine (`replay_of_run_id`).

## 6. Rôles (`004_roles.sql`, ADR-015)

| Rôle | Utilisé par | Droits |
|---|---|---|
| `cv_owner` | migrations, administrateur | propriétaire de tout ; seul à pouvoir purger |
| `cv_ingest` | n8n | `EXECUTE` sur les 4 fonctions du pipeline, **aucun accès aux tables** |
| `cv_api` | FastAPI | `SELECT` uniquement, sans `raw_text` ni `raw_llm_output` (droits par colonne) |
