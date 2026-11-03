# Taxonomies fermées

Ces listes sont la **source de vérité** des valeurs autorisées. Elles existent en trois endroits
qui doivent rester synchronisés :

| Où | Rôle |
|---|---|
| `n8n/schemas/cv_extraction.schema.json` (`enum`) | contraindre la sortie du LLM |
| `db/migrations/002_reference_data.sql` (tables `ref_*`) | contraindre la base (FK) et fournir les libellés |
| ce document | définitions humaines, réutilisées dans le prompt |

> Ajouter une valeur = 1 nouvelle migration `INSERT INTO ref_...` + mise à jour du `enum` du schéma
> (nouvelle version du schéma) + mise à jour de ce fichier.

---

## `profile_category` — catégorie de profil du candidat

Une seule valeur par candidat : le profil **dominant** d'après le titre et les expériences récentes.
`null` si le CV ne permet pas de trancher.

| Code | Libellé | Définition |
|---|---|---|
| `backend` | Backend | Développement serveur, API, bases de données côté application |
| `frontend` | Frontend | Interfaces web (HTML/CSS/JS, frameworks UI) |
| `fullstack` | Fullstack | Front **et** back de façon significative |
| `mobile` | Mobile | Applications iOS / Android / cross-platform |
| `data` | Data | Data engineering, data science, BI, ML |
| `devops` | DevOps / Infra | CI/CD, cloud, système, réseau, SRE |
| `design` | Design | UX / UI design, graphisme produit |
| `management` | Management | Chef de projet, product owner, manager d'équipe |
| `other` | Autre | Profil identifiable mais hors des catégories ci-dessus |

## `skill_category` — catégorie d'une compétence

| Code | Libellé | Exemples |
|---|---|---|
| `programming_language` | Langage de programmation | Python, Java, TypeScript, SQL |
| `framework` | Framework / bibliothèque | Django, React, Spring Boot |
| `database` | Base de données | PostgreSQL, MongoDB, Redis |
| `tool` | Outil | Git, Docker, Jira, Figma |
| `cloud` | Cloud | AWS, Azure, GCP |
| `methodology` | Méthodologie | Scrum, TDD, Merise |
| `soft_skill` | Savoir-être | Communication, leadership |
| `other` | Autre | Tout le reste |

> Le code est `programming_language` (et non `language`) pour éviter que le LLM y range
> les langues parlées (« Anglais »), qui ont leur propre rubrique.

## `language_level` — niveau de langue (CECRL)

| Code | Rang | Libellé | Correspondances brutes usuelles (indicatif) |
|---|---|---|---|
| `A1` | 1 | Débutant | notions, débutant |
| `A2` | 2 | Élémentaire | élémentaire |
| `B1` | 3 | Intermédiaire | intermédiaire, scolaire |
| `B2` | 4 | Intermédiaire avancé | bon niveau, professionnel |
| `C1` | 5 | Avancé | courant, fluent |
| `C2` | 6 | Maîtrise | bilingue, maîtrise |
| `native` | 7 | Langue maternelle | natif, langue maternelle |

Le **rang** permet des requêtes du type « au moins B2 » (`rank >= 4`).
Le niveau brut est **toujours** conservé (`level_raw`) : la correspondance brut → CECRL est une
normalisation, donc vérifiable et corrigeable (étape 6).

## `employment_type` — type de contrat d'une expérience

| Code | Libellé | Correspondances usuelles |
|---|---|---|
| `full_time` | Temps plein | CDI, CDD, temps plein |
| `part_time` | Temps partiel | temps partiel, mi-temps |
| `internship` | Stage | stage, stagiaire (**uniquement**) |
| `apprenticeship` | Alternance | alternance, apprentissage, contrat de professionnalisation |
| `freelance` | Freelance | freelance, indépendant, consultant indépendant |
| `other` | Autre | bénévolat, job étudiant… |

`null` si le CV ne précise pas le type. La mention écrite est **toujours** conservée dans
`employment_type_raw` (« CDI », « Alternance »…). L'alternance compte dans l'ancienneté, le stage non
(ADR-013).

## Codes normalisés (normes externes, sans table de référence)

| Champ | Norme | Format | Règle |
|---|---|---|---|
| `language_code` | ISO 639-1 | `^[a-z]{2}$` (`fr`, `en`, `mg`) | à partir de la langue écrite |
| `country_code` | ISO 3166-1 alpha-2 | `^[A-Z]{2}$` (`MG`, `FR`) | **seulement si le pays est écrit**, jamais déduit d'une ville |

La valeur écrite reste à côté (`name_raw`, `country`).
Ces normes comptent des centaines de valeurs stables : un `CHECK` de format suffit, une table serait du bruit.

---

## Statuts (pas des tables de référence)

Ce sont des états **internes au pipeline**, stables et sans libellé à afficher : un simple `CHECK`
suffit (cf. ADR-007).

### `cv_documents.status`

| Code | Signification |
|---|---|
| `received` | fichier détecté, ligne créée |
| `processing` | extraction en cours |
| `done` | candidat inséré, contrôles qualité OK |
| `needs_review` | candidat inséré, mais au moins une raison (valeur invalide écartée, contrôle qualité, warning du LLM) |
| `failed` | échec (PDF sans texte, erreur LLM, JSON invalide après nouvel essai…) — `status_reason` obligatoire |
| `purged` | données personnelles effacées, seul le hash reste (ADR-016) — `status_reason` obligatoire |

### `extraction_runs.status`

`running` → `succeeded` | `failed` (`error_message` obligatoire si `failed`).
