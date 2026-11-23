# Roadmap

Règle : on ne passe à l'étape suivante qu'après validation de la précédente.
Chaque étape se termine par une **vérification concrète**.

## ✅ Étape 1 — Cadrage
- [x] Principes « À RETENIR »
- [x] Besoins, contraintes, outils
- [x] Décisions de cadrage (déclencheur, volume, format, sortie, infra, périmètre)

## ✅ Étape 2 — Architecture détaillée & contrat de données
- [x] Schéma JSON de sortie IA (`n8n/schemas/cv_extraction.schema.json`)
- [x] Taxonomies fermées (catégories de profil, catégories de compétences, niveaux de langue)
- [x] Modèle de données PostgreSQL (MCD → MLD → `db/migrations/001_init.sql`)
- [x] Diagramme détaillé du workflow n8n (nœuds, branches d'erreur, statuts)
- **Vérification** : le schéma SQL s'applique sans erreur ; un JSON d'exemple valide le JSON Schema.
  → `scripts/check_db.sh` et `scripts/check_contract.sh`

## ✅ Étape 2b — Durcissement (suite à la revue)
- [x] Corrections : ordre des dates par périodes, ancienneté plafonnée à aujourd'hui, formation en cours avec fin
      prévue, recherche par id d'exécution n8n
- [x] Contrat 1.1.0 : valeurs brutes, `country_code`, `apprenticeship`, `warnings` ; schéma déplié pour n8n
- [x] Deux indicateurs d'ancienneté (avec/sans stages), `NULL` si inconnu
- [x] API d'ingestion SQL (`003_ingest.sql`) : `register_document`, `start_extraction`, `ingest_cv`, `mark_failed`
- [x] Rôles `cv_owner` / `cv_ingest` / `cv_api` (`004_roles.sql`)
- [x] Purge et politique de rétention
- [x] Jeu de test : 3 CV fictifs en PDF + JSON attendus, ingérés de bout en bout
- **Vérification** : `scripts/check_contract.sh`, `scripts/check_db.sh`, `scripts/build_test_cvs.sh --check-only`

## ✅ Étape 3 — Environnement
- [x] `docker-compose.yml` : n8n + PostgreSQL (2 bases : `n8n_db`, `cv_db`), réseau `cvnet`, volumes
- [x] `.env.example`, `.gitignore`, dossiers `data/inbox|processed|failed`
- [x] Configuration n8n 2.x : `NODES_EXCLUDE`, `N8N_RESTRICT_FILE_ACCESS_TO`, `N8N_CONCURRENCY_PRODUCTION_LIMIT=2`
- [x] Choix du fournisseur LLM + credentials dans n8n (Postgres importée ; Gemini dès que `GEMINI_API_KEY` est renseignée)
- **Vérification** : `docker compose up -d` OK ; n8n accessible ; le Local File Trigger est visible ; n8n se connecte à `cv_db`.

## ✅ Étape 4 — MVP du workflow
- [x] Trigger → lecture PDF → extraction texte → LLM structuré → insertion en base (workflow `cv_ingest`)
- [x] Prompt v1 (`n8n/prompts/extract_cv.v1.md`), puis v2 (correctif de localisation)
- **Vérification** : déposer 1 CV fictif dans `inbox/` → données en base.
  → cv_01 `done` en ~5 s ; les 3 CV de test sont ingérés (86/88, 85/92, 90/90 champs identiques).

## ✅ Étape 5 — Robustesse
- [x] Idempotence (hash SHA-256) : doublons et documents purgés supprimés de `inbox/`, reprise des traitements interrompus
- [x] Statuts + déplacement des fichiers (`processed/<id>_…`, `failed/<id>_…`)
- [x] Workflow d'erreur (Error Trigger) `cv_ingest_error` + sorties d'erreur par nœud
- [x] Validation JSON + réparation automatique (auto-fix du parser) + 3 essais sur erreur d'API
- [x] Détection de PDF sans texte (scanné) → `failed` avec raison claire ; PDF corrompu → `unreadable_pdf`
- **Vérification** : déposer 2 CV en même temps + 1 doublon + 1 PDF scanné → comportements attendus.
  → `scripts/e2e_check.sh` : 13/13 (deux passages).

## ✅ Étape 6 — Qualité & évaluation
- [x] Jeu de test : **10 CV** fictifs évalués (3 écrits à la main + 7 générés, 6 mises en page, fr/en) + 2 PDF
      d'erreur — réduit de 20-30 à 10 pour le quota gratuit de Gemini ; guide `docs/ANNOTATION_GUIDE.md`
- [x] Normalisation : dates (003), compétences (catalogue enrichi, ADR-025), langues (grille du prompt,
      pas de table d'alias, ADR-027)
- [x] Retours à la ligne du PDF : textes sur une ligne, URL sans espace (`006`, ADR-024) ; rejeu sans LLM
- [x] Ambiguïtés de vérité terrain tranchées (« BTS SIO » → `BTS` + `SIO`) ; prompt v3 (diplôme / spécialité,
      `company` null sans employeur)
- [x] Tokens : non transmissibles par le flux n8n → mesurés par l'évaluation (ADR-026)
- [x] Script d'évaluation `scripts/evaluate.py` (+ `--replay`, consommation, hygiène des données)
- **Vérification** : rapport d'évaluation ≥ 90 % sur les rubriques principales.
  → `tests/reports/eval_20261201-2103_v3.md` : rubriques principales de 98,5 à 100 % (référence v2 : 97,9 à 100 %),
  0 valeur avec retour à la ligne en base ; `scripts/e2e_check.sh` repassé avec le prompt v3. 22 appels LLM au total.

## ✅ Étape 7 — API FastAPI
- [x] Service `api` dans Docker Compose (`127.0.0.1:8000`, lecture seule, non root ; ADR-029)
- [x] Endpoints : liste paginée/filtrée des CV, détail d'un CV, statistiques agrégées, taxonomies
- [x] Authentification par clé d'API `X-API-Key` (ADR-030)
- **Vérification** : documentation OpenAPI (`/docs`) fonctionnelle, tests d'API.
  → `scripts/check_api.sh` : 60 tests ; http://localhost:8000/docs.

## ✅ Étape 8 — Dashboard Next.js
- [x] Service `web` dans Docker Compose (`127.0.0.1:3000`, Next.js 16, lecture seule, non root ; ADR-031)
- [x] Vue d'ensemble : répartition des profils, top compétences, langues, tranches d'âge, CV par statut
- [x] Liste (filtres dans l'URL, tris, pagination) + fiche détaillée d'un candidat
- [x] Accès protégé par HTTP Basic (proxy Next.js, ADR-032)
- **Vérification** : dashboard alimenté par les CV de test.
  → les 10 CV de test repassés dans le pipeline (10 appels) ; `scripts/check_web.sh` : 17 contrôles ;
  http://localhost:3000

## ✅ Étape 8b — Dashboard v2 (interface)
- [x] Identité visuelle : polices « gothic » américaines auto-hébergées, palette, logo original, barre de navigation fixe
- [x] Page de connexion + session signée (remplace la fenêtre HTTP Basic), déconnexion, anti-force brute (ADR-033)
- [x] Graphiques clairs et interactifs (clic pour filtrer, infobulles, légendes) (ADR-034)
- [x] Filtres v2 de la page Candidats (instantanés, compétences avec autocomplétion, filtres actifs, tri par colonne)
- **Vérification** : `scripts/check_web.sh` (connexion, session, redirections, aucun secret exposé) + captures.
  → 30 contrôles ; 78 tests unitaires ; 65 tests d'API (`GET /api/v1/skills` ajouté).

## ✅ Étape 8c — Mise en production
- [x] ~~Deux environnements (production / test)~~ → remplacé le jour même par un **environnement unique** et
      `scripts/reset.sh` qui vide tout en une commande (ADR-035 puis ADR-037)
- [x] Plateforme homogène en français : raisons « À vérifier » traduites, pages d'erreur, remarques du LLM (ADR-036)
- [x] Prompt v4 (localisation et langues de cv_10, remarques en français), mesuré sur 2 passages : 0 erreur
- [x] Production remise à zéro, dashboard vide, prête pour de vrais dépôts
- [x] Page « À traiter » : **Valider** ou **Supprimer** un CV à vérifier ; échecs affichés, rangés dans `failed/` (ADR-038)
- **Vérification** : `check_db.sh` (8 suites), `check_api.sh` (65 + 9 tests), `check_web.sh` ; boutons testés
  dans Chrome sur un CV fictif ; `reset.sh` testé sur une pile jetable. 25 appels LLM pour l'étape.

## Étape 9 (v2) — Classement / comparaison
> Mise de côté le 2026-12-02 au profit de l'étape 8b ; plan proposé (offres déposées dans `data/offers/inbox/`,
> score SQL explicable, embeddings de noms de compétences avec pgvector, garde-fous contre les biais).
- [ ] Saisie d'une offre d'emploi
- [ ] Matching CV ↔ offre (embeddings + pgvector et/ou agent IA)
- [ ] Explicabilité du score + garde-fous contre les biais
