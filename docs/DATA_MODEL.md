# Modèle de données — `cv_db`

Source de vérité : `db/migrations/`. Ce document explique le **pourquoi** et donne la vue d'ensemble.
Vérification : `scripts/check_db.sh` (applique les migrations sur un PostgreSQL jetable et lance `db/tests/`).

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
        text status "received|processing|done|failed|needs_review"
        text status_reason "required if failed/needs_review"
        text raw_text
    }
    extraction_runs {
        bigint id PK
        bigint document_id FK
        text status "running|succeeded|failed"
        text llm_model
        text prompt_version
        text schema_version
        jsonb raw_llm_output
        int duration_ms "generated"
    }
    candidates {
        bigint id PK
        bigint document_id FK,UK
        bigint extraction_run_id FK,UK "composite FK with document_id"
        text first_name
        text last_name
        date birth_date
        text profile_category FK
        text_array interests
    }
    experiences {
        bigint id PK
        bigint candidate_id FK
        smallint sort_order
        text employment_type FK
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
| `sort_order` + `UNIQUE (candidate_id, sort_order)` | Conserve l'ordre du CV (souvent antéchronologique) sans dépendre de l'ordre d'insertion. |
| `skills` + `candidate_skills` (N-N) | Le « top compétences » compte des compétences **normalisées**, et on garde le nom brut pour l'audit (ADR-012). |
| `technologies`, `interests` en `text[]` | Listes libres sans cycle de vie propre ni requêtes d'agrégation prévues en v1. Une table serait de la sur-normalisation. |
| Langue : `language_code` ISO 639-1 | Une norme fermée existante : « Anglais », « English » et « anglais » donnent tous `en`. |
| `ON DELETE CASCADE` depuis `cv_documents` | RG6 : une seule requête efface une personne. Le catalogue `skills` (non personnel) est conservé. |
| Âge et ancienneté en **vues** | RG7 : une valeur stockée devient fausse avec le temps (ADR-011). |

## 4. Vues

- **`v_candidate_experience`** : années d'expérience professionnelle = longueur de l'**union** des
  périodes (`range_agg` fusionne les chevauchements), stages exclus. Une expérience en cours se termine
  aujourd'hui. Une fin inconnue ne compte que la période de début (estimation prudente).
- **`v_candidates`** : candidat + statut du document + `age` + `years_of_experience`.
  L'âge est approximatif (±1 an) si seule l'année de naissance est connue.
