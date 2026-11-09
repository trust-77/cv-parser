# CV de test (fictifs)

Toutes les personnes, entreprises, écoles et coordonnées sont **inventées** (emails en `example.test`).
Aucun vrai CV ne doit jamais être ajouté ici.

| Fichier | Mise en page | Ce qu'il teste | Statut attendu |
|---|---|---|---|
| `cv_01_single_column.pdf` | 1 colonne, classique | cas nominal ; stage → 2ᵉ indicateur d'ancienneté ; compétences hors catalogue (`power bi`, `pandas`…) créées non curées | `done` |
| `cv_02_two_columns.pdf` | 2 colonnes (barre latérale) | **ordre de lecture** (voir ci-dessous) ; freelance sans entreprise ; projet ; certification au mois ; URL coupée sur deux lignes | `done` |
| `cv_03_trap.pdf` | 1 colonne, dense | alternance (compte dans l'ancienneté) ; formation en cours avec fin prévue ; « Juin 2023 – 2023 » ; compétences en vrac avec doublons (JS/JavaScript, PostgreSQL/Postgres, Python/python) ; ville sans pays (pas de `country_code`) ; niveaux de langue ambigus (« lu, écrit » → `null`) | `done` |
| `cv_04_scanned.pdf` | image seule (cv_01 rendu en PNG) | PDF « scanné » sans couche texte | `failed · no_text_layer` |
| `cv_05_corrupt.pdf` | PDF tronqué (4 000 premiers octets de cv_02) | PDF illisible | `failed · unreadable_pdf` |
| `cv_06_english_devops.pdf` | 1 colonne, **en anglais** | devops, pays hors MG/FR (MU), dates « 03/2021 – Present », temps partiel | `done` |
| `cv_07_table_design.pdf` | expériences **en tableau** | design, date de naissance complète, stage sans description | `done` |
| `cv_08_two_pages_management.pdf` | **2 pages** | management senior, « depuis 2019 », freelance sans entreprise, 2 certifications | `done` |
| `cv_09_compact_junior.pdf` | **compacte** | **sans email ni résumé**, alternance, certification sans date, projet | `done` |
| `cv_10_sidebar_mobile_freelance.pdf` | barre latérale **gauche** | mobile, freelance, compétences avec alias et doublon (Node, Postgres, Kotlin ×2), « bilingue », TOEIC | `done` |
| `cv_11_sidebar_right_fullstack.pdf` | barre latérale **droite** | fullstack, année de naissance seule, CDD, temps partiel, 2 postes au même intitulé | `done` |
| `cv_12_other_profile.pdf` | 1 colonne | profil `other` (hors informatique), niveaux de langue non normalisables | `done` |

Les CV 06 à 12 sont **générés** (`scripts/generate_test_cvs.py`) à partir de leur JSON attendu, qui est la seule
source de vérité, et d'une mise en page (`tests/fixtures/generator/layouts.json`). Les CV 01 à 05 sont écrits à la
main. Règles d'annotation : `docs/ANNOTATION_GUIDE.md`.

- Sources : `src/*.html`. Génération et vérification : `scripts/build_test_cvs.sh` (Chrome headless + `pdftotext`).
  Un PDF régénéré a un autre SHA-256 (date de création intégrée) : ne régénérer que si une source change.
- Vérité terrain : `../expected/<même nom>.json` = la sortie **parfaite** attendue du LLM (contrat 1.1.0).
  Elle est validée contre le schéma (`scripts/check_contract.sh`) et ingérée de bout en bout
  (`db/tests/900_fixtures_test.sql`).

## Observation : l'extraction de texte d'un PDF en 2 colonnes

`pdftotext` sur `cv_02_two_columns.pdf` montre deux défauts que le LLM recevra en entrée :

1. **Colonnes entremêlées** en mode par défaut : `COMPÉTENCES` est suivi de `EXPÉRIENCES`, puis des compétences.
   En mode `-layout`, les colonnes sont côte à côte sur les mêmes lignes.
2. **Césure « réparée » à tort** : `github.com/camille-lefevre-` + `exemple` donne
   `github.com/camille-lefevreexemple`. L'URL est fausse, alors que le texte n'est ni vide ni illisible.

C'est le principe « garbage in, garbage out » rendu concret. À comparer avec l'extraction de n8n
(*Extract from File*, basée sur pdf.js) à l'étape 4 ; l'évaluation de l'étape 6 mesurera l'impact.
