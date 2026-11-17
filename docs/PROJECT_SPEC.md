# Spécification du projet — CV Parser

## 1. Objectif

Construire une application fullstack de bout en bout :

```
Réception CV (PDF) → Structuration IA (n8n) → Stockage (PostgreSQL) → API (FastAPI) → Dashboard (Next.js)
```

**Périmètre v1** : structurer les rubriques d'un CV.
**Perspective v2** : classer / comparer les candidats (par exemple face à une offre d'emploi).

## 2. Décisions de cadrage (validées)

| # | Sujet | Décision |
|---|---|---|
| 1 | Déclencheur | Nouveau fichier PDF déposé dans un dossier du serveur (`data/inbox/`) |
| 2 | Volume | Projet perso : **2 CV traités simultanément au maximum** |
| 3 | Formats | **PDF uniquement** (v1) |
| 4 | Sortie | **PostgreSQL** avec un schéma relationnel adapté |
| 5 | Infra | **Docker Compose** : n8n + PostgreSQL (+ FastAPI + Next.js plus tard) sur un réseau commun |
| 6 | Périmètre IA | Structuration uniquement (v1), classement/comparaison en perspective (v2) |
| 7 | Nature | Projet personnel d'apprentissage, objectif : application fullstack complète |

## 3. Architecture cible

```
                    ┌──────────────────────── docker network: cvnet ────────────────────────┐
                    │                                                                         │
 data/inbox/*.pdf ──┼─► n8n ──(LLM API)──► extraction structurée                              │
  (volume monté)    │    │                                                                    │
                    │    └──► PostgreSQL ◄──── FastAPI (lecture) ◄──── Next.js (dashboard)    │
                    │         ├─ n8n_db (métadonnées n8n)                                     │
                    │         └─ cv_db  (données métier)                                      │
                    └─────────────────────────────────────────────────────────────────────────┘
```

### Pipeline n8n (vue logique — détaillée à l'étape 2)

1. **Trigger** : Local File Trigger sur `/data/cvs/inbox` (polling, attente fin d'écriture, filtre `*.pdf`)
2. **Lecture** : Read/Write Files from Disk → binaire
3. **Idempotence** : calcul du hash SHA-256 → si déjà en base, on arrête
4. **Enregistrement initial** : ligne `cv_documents` avec statut `processing`
5. **Extraction texte** : Extract from File (PDF) → texte brut
6. **Contrôle qualité du texte** : texte vide ou trop court → statut `failed` (probablement un PDF scanné, OCR hors périmètre v1)
7. **Extraction IA** : LLM à sortie structurée selon `cv_extraction.schema.json`
8. **Validation + normalisation** : nœud Code (dates, niveaux de langue, compétences, déduplication)
9. **Insertion** : transaction SQL (candidat + tables filles)
10. **Finalisation** : statut `done`, déplacement du fichier vers `processed/` (ou `failed/`)
11. **Workflow d'erreur** : Error Trigger → statut `failed` + message d'erreur en base

### Statuts d'un CV

`received` → `processing` → `done` | `failed` | `needs_review`

## 4. Données à extraire

> Contrat finalisé à l'étape 2 : `n8n/schemas/cv_extraction.schema.json` (source de vérité),
> taxonomies dans `docs/TAXONOMIES.md`, modèle dans `docs/DATA_MODEL.md`.

| Rubrique | Champs principaux |
|---|---|
| Identité | nom, prénom, titre/poste visé, date de naissance (souvent absente), localisation |
| Contact | email, téléphone, LinkedIn, GitHub, site |
| Profil | résumé, **catégorie de profil** (taxonomie fermée). Les années d'expérience sont **calculées** en base, pas extraites (ADR-011) |
| Formations | diplôme, domaine, établissement, ville/pays, date début, date fin, en cours |
| Expériences | poste, entreprise, type (CDI, stage, freelance…), lieu, date début, date fin, en cours, description, technologies citées |
| Compétences | nom brut + catégorie (LLM) ; nom normalisé par dictionnaire d'alias (ADR-012) |
| Langues | langue, code ISO 639-1, niveau brut, niveau normalisé (CECRL A1→C2 / natif) |
| Certifications | nom, organisme, date |
| Projets | nom, description, technologies |
| Centres d'intérêt | liste libre |

**Points d'attention dashboard**
- **Âge** : la date de naissance est souvent absente → champ nullable, l'âge est **calculé** (jamais stocké en dur), et le dashboard affiche la part de CV sans âge.
- **Type de profil** : nécessite une **taxonomie fermée** définie à l'avance, sinon l'IA invente des catégories et les graphiques deviennent illisibles.
- **Compétences** : normalisation indispensable (« JS », « Javascript », « JavaScript ES6 » → `javascript`).

## 5. Les « À RETENIR » du projet

1. L'IA n'est qu'un maillon : déterministe autour, probabiliste au centre.
2. La qualité du texte extrait conditionne tout (*garbage in, garbage out*).
3. Le schéma de sortie se définit **avant** le prompt.
4. Extraction ≠ Agent : un appel LLM structuré suffit pour la v1.
5. Extraire ≠ normaliser : la normalisation est une étape à part.
6. L'IA invente → « null si absent », température basse, validation systématique.
7. Un CV = données personnelles (loi malgache n° 2014-038 ; RGPD si candidats européens) → choix du fournisseur LLM, durée de conservation, aucun vrai CV dans Git.
8. Sans jeu de test (20-30 CV fictifs + résultats attendus), on ne mesure rien.

## 6. Exigences non fonctionnelles

- **Traçabilité** : pour chaque CV, conserver le hash, le texte brut, la sortie IA brute, le modèle, la version de prompt, les durées et les erreurs.
- **Idempotence** : un fichier déjà traité n'est jamais retraité (sauf retraitement explicite).
- **Robustesse** : aucun CV « perdu » ; tout échec finit en statut `failed` avec un message.
- **Concurrence** : au plus 2 exécutions simultanées.
- **Qualité** : objectif de plus de 90 % de champs corrects sur les rubriques principales, mesuré sur le jeu de test.

## 7. Stack

| Couche | Technologie |
|---|---|
| Orchestration | n8n 2.43.8 (version figée, auto-hébergé, Docker) |
| LLM | Google Gemini 3.5 Flash-Lite (ADR-017) |
| Base de données | PostgreSQL 16+ |
| API | FastAPI 0.162 (Python 3.12, Pydantic v2, psycopg 3), clé d'API |
| Front | Next.js 16 (App Router, TypeScript strict, Tailwind CSS), graphiques Recharts, League Gothic + Libre Franklin, connexion par session signée |
| Infra | Docker Compose, réseau dédié `cvnet` |

## 8. Rétention des données

> Un CV est une donnée personnelle (loi malgache n° 2014-038 ; RGPD si candidats européens). Principe commun :
> ne garder que ce qui sert la finalité, pas plus longtemps que nécessaire, et pouvoir effacer sur demande.
> Les durées ci-dessous sont des choix de projet, à revalider si le projet sort du cadre personnel.

### Où sont les données personnelles

| Emplacement | Contenu | Effacé par |
|---|---|---|
| `candidates` + tables filles | données structurées | `purge_candidate()` |
| `cv_documents.raw_text`, `file_name` | texte intégral du CV, nom du fichier | `purge_candidate()` |
| `extraction_runs.raw_llm_output`, `error_message` | sortie IA brute, messages pouvant citer le CV | `purge_candidate()` |
| `data/processed/`, `data/failed/` | le PDF lui-même | suppression du fichier (manuelle, automatisable étape 5) |
| historique d'exécutions n8n (`n8n_db`) | binaire, texte et sortie IA de chaque exécution | **élagage n8n** (`EXECUTIONS_DATA_PRUNE`, `EXECUTIONS_DATA_MAX_AGE`), à configurer à l'étape 3 |
| fournisseur LLM | prompt (= texte du CV) | politique du fournisseur → critère de choix à l'étape 3 |
| sauvegardes éventuelles | tout | rotation des sauvegardes ≤ durée de rétention |

### Durées

- **Données d'un CV : 2 ans maximum après réception.** C'est la durée maximale recommandée par la CNIL pour un
  candidat non retenu. La vue `v_retention_due` liste les documents à purger.
- **Historique d'exécutions n8n : 7 jours** (suffisant pour déboguer).
- **Demande d'effacement** : traitée sans attendre l'échéance, avec la même procédure.

### Procédure de purge (rôle `cv_owner` uniquement)

```sql
SELECT * FROM v_retention_due;                              -- ce qui a dépassé 2 ans
SELECT * FROM purge_candidate(42, 'retention 2 years');     -- ou 'erasure request'
```

Puis supprimer le PDF correspondant : `data/processed/<document_id>_*.pdf` ou `data/failed/<document_id>_*.pdf`.

Après la purge, le document devient une **pierre tombale** : seul son hash SHA-256 est conservé (statut `purged`).
Si le même fichier est redéposé, `register_document()` répond `purged` et le workflow supprime le fichier sans le
traiter. Un **nouveau** CV de la même personne (fichier différent) sera traité normalement.
