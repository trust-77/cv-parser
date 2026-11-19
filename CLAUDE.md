# CLAUDE.md — CV Parser (n8n + IA + PostgreSQL + FastAPI + Next.js)

> Ce fichier est lu automatiquement par Claude Code à chaque session.
> Il contient les règles de travail. Le détail du projet est dans `docs/`.

@docs/PROJECT_SPEC.md
@docs/ROADMAP.md
@docs/DECISIONS.md

---

## 1. Contexte en une phrase

Projet personnel d'apprentissage : un pipeline qui **reçoit des CV PDF** déposés dans un dossier,
les **structure par IA** (formations, expériences, compétences, langues…) via **n8n**,
les **stocke dans PostgreSQL**, les **expose via une API FastAPI** et les **visualise dans un dashboard Next.js**.

Le développeur (Toky) est étudiant en Master Génie logiciel & Bases de données et apprend
l'automatisation / les agents IA. **Le projet est aussi pédagogique** : explique tes choix.

## 2. Mode de travail (OBLIGATOIRE)

1. **Étape par étape.** On suit `docs/ROADMAP.md`. Ne commence jamais l'étape N+1 sans validation explicite.
2. **Planifier avant de coder.** Pour toute tâche non triviale : propose un plan court (fichiers touchés,
   choix techniques, risques), attends le « go », puis implémente.
3. **Expliquer comme un mentor.** Après chaque livrable : ce qui a été fait, pourquoi, et 2-3 « À RETENIR ».
4. **Petits incréments testables.** Chaque étape se termine par une vérification concrète
   (commande à lancer, requête SQL, CV de test qui passe).
5. **Tenir la doc à jour.** Toute décision structurante → une entrée dans `docs/DECISIONS.md`.
   Toute étape terminée → cocher dans `docs/ROADMAP.md`.
6. **Langue.** Échanges et documentation en **français**. Code, noms de tables/colonnes, variables,
   commits en **anglais**.

## 3. Règles techniques

### Général
- Ne jamais committer de secret. Toute config sensible passe par `.env` (ignoré) avec un `.env.example` à jour.
- Ne jamais committer de vrais CV. Les CV de test sont **fictifs** et vont dans `tests/fixtures/cvs/`.
- Commits courts au format Conventional Commits (`feat:`, `fix:`, `docs:`, `chore:`…).

### Docker / n8n (pièges connus, n8n ≥ 2.0)
- Le nœud **Local File Trigger est désactivé par défaut depuis n8n 2.0** → le réactiver via `NODES_EXCLUDE`
  (garder `executeCommand` exclu si on n'en a pas besoin).
- **`N8N_RESTRICT_FILE_ACCESS_TO` restreint l'accès disque par défaut (`~/.n8n-files`)** → le pointer
  explicitement vers le dossier monté des CV (ex. `/data/cvs`).
- Sur un dossier monté en volume Docker, activer l'option **« Use Polling »** du Local File Trigger
  (les événements fichiers natifs ne traversent pas toujours le bind mount) et **« Await Write Finish »**.
- Limiter le parallélisme à 2 exécutions : `N8N_CONCURRENCY_PRODUCTION_LIMIT=2`.
- **Docker est rootless sur la machine de dev** : l'uid `node` du conteneur n'a pas de droits sur `./data` →
  `group_add: ["0"]` (ADR-019). `fs` n'est autorisé dans les nœuds Code que pour les fichiers sous `/data/cvs`
  (ADR-018).
- Un **workflow d'erreur doit être publié** (actif), sinon n8n refuse de l'exécuter.
- **Fermer un workflow ouvert dans l'éditeur avant de l'importer par la CLI** : la sauvegarde automatique de
  l'éditeur écrase l'import. Ce qui a réellement tourné se vérifie dans `extraction_runs` (ADR-023).
- n8n utilise PostgreSQL pour ses propres métadonnées, mais dans une **base séparée** de la base métier.
- Les workflows n8n sont **versionnés** : export JSON dans `n8n/workflows/` après chaque modification
  avec `scripts/n8n_export_workflows.sh`, qui retire les données d'instance (nom et email du propriétaire,
  versions, dates : ADR-022). Ne jamais committer un export brut.
- Les prompts IA sont versionnés dans `n8n/prompts/` (un fichier par version, ex. `extract_cv.v1.md`),
  et chaque CV traité enregistre la version de prompt + le modèle utilisé. **Un prompt déjà utilisé ne se
  modifie plus** : on crée la version suivante. Aucune accolade dans un prompt (template LangChain).

### IA / extraction
- **Pas d'AI Agent pour l'extraction** : un appel LLM à sortie structurée
  (Information Extractor ou Basic LLM Chain + Structured Output Parser) suffit.
- Le **schéma JSON de sortie** (`n8n/schemas/cv_extraction.schema.json`) est la source de vérité du contrat IA.
- Règle anti-hallucination dans le prompt : **« si l'information est absente, renvoyer null, ne jamais déduire »**.
- Température basse (0 à 0.2). Toujours valider le JSON avant insertion en base.
- Toujours conserver le **texte brut extrait** et la **sortie IA brute** (JSONB) pour audit et retraitement.

### Base de données
- PostgreSQL. Migrations en **SQL versionné** dans `db/migrations/` (`001_init.sql`, `002_...sql`).
- **Une migration appliquée dans un environnement partagé ne se modifie plus : on en ajoute une nouvelle.**
  (Tant qu'elle n'a tourné que sur une base jetable, via `scripts/check_db.sh`, on peut encore la modifier.)
- Modèle relationnel normalisé (candidat → expériences, formations, compétences, langues…)
  + colonnes JSONB pour le brut. Contraintes (FK, CHECK, UNIQUE) explicites.
- Idempotence : un même fichier (hash SHA-256) ne doit jamais être traité deux fois.

### API (FastAPI)
- Python 3.12+, Pydantic v2, **SQL direct (psycopg 3)**, lecture seule, connectée en `cv_api_user` (ADR-029).
- Documentation OpenAPI automatique, endpoints paginés, clé d'API `X-API-Key` obligatoire sur `/api/v1` (ADR-030).
- Toute requête sur `cv_documents` / `extraction_runs` liste ses colonnes (droits par colonne).
- Images Docker multi-étapes : **toujours nommer la cible** (`runtime` / `test`).

### Front (Next.js)
- Next.js 16, App Router, TypeScript strict. Consomme uniquement l'API FastAPI (jamais la BD directement),
  **depuis le serveur** : la clé reste dans `src/lib/api.ts` (`server-only`), jamais de variable `NEXT_PUBLIC_*`.
- Accès protégé par une **page de connexion et une session signée** (`SESSION_SECRET`), vérifiée dans
  `src/proxy.ts` (le « middleware » de Next ≤ 15 ; ADR-033). Une redirection émise par le proxy doit être absolue.
- Pages derrière la connexion dans le groupe de routes `app/(dashboard)/` (barre de navigation) ; `/login` à part.
- Graphiques : une couleur par série nominale, rampe d'une seule teinte validée pour l'ordonné, gris = inconnu,
  clic pour filtrer, tableau de repli (ADR-034). Polices auto-hébergées (Fontsource), jamais de CDN.
- Types de l'API générés (`scripts/build_api_types.sh`) après toute modification de l'API.
- Outillage Node **dans Docker** (`node:22.23.4-alpine3.24`, npm 11) : Node de l'hôte trop ancien (ADR-031).

## 4. Arborescence cible

```
cv-parser/
├── CLAUDE.md
├── docker-compose.yml
├── .env.example
├── docs/                    # Spécification, roadmap, décisions
├── data/                    # (gitignored) dossiers surveillés
│   ├── inbox/               #   dépôt des nouveaux CV
│   ├── processed/           #   CV traités avec succès
│   └── failed/              #   CV en échec
├── n8n/
│   ├── workflows/           # exports JSON versionnés
│   ├── prompts/             # prompts versionnés
│   └── schemas/             # JSON Schema du contrat IA
├── db/
│   ├── migrations/          # SQL versionné
│   └── seeds/
├── api/                     # FastAPI (étape 7)
├── web/                     # Next.js (étape 8)
└── tests/
    ├── fixtures/cvs/        # CV fictifs
    └── fixtures/expected/   # JSON attendus (vérité terrain)
```

## 5. Commandes utiles (à compléter au fil du projet)

Deux environnements (ADR-035) : **production** par défaut (`.env`, ports 3000/8000/5678, `./data`) et **test**
(`.env.test`, 3001/8001/5679, `./data-test`). Préfixer une commande par `CV_ENV=test` pour viser le test.
**Les CV fictifs, l'évaluation et `e2e_check.sh` ne tournent QUE sur le test** (les scripts refusent la production).

```bash
scripts/test_env.sh init|up|stop|destroy|status   # environnement de test, démarré à la demande
cp .env.example .env                 # 1er démarrage : puis remplacer chaque valeur (openssl rand -hex 24)
docker compose up -d --wait          # démarrer la stack (attend que tout soit healthy)
scripts/n8n_import_credentials.sh    # créer/mettre à jour les credentials n8n depuis .env
scripts/migrate.sh                   # appliquer les nouvelles migrations sur une base existante
scripts/n8n_import_workflows.sh      # importer + publier n8n/workflows/*.json (environnement neuf)
scripts/n8n_export_workflows.sh      # exporter les workflows après modification dans l'UI (version nettoyée)
CV_ENV=test scripts/e2e_check.sh     # scénario de bout en bout (environnement de test uniquement, 2 appels LLM)
docker compose logs -f n8n           # suivre n8n
docker compose exec db psql -U $POSTGRES_USER -d cv_db   # console SQL
scripts/check_db.sh                  # migrations + tests SQL sur un PostgreSQL jetable
scripts/check_contract.sh            # schéma IA : exemples valides/invalides + synchro du schéma déplié
scripts/build_llm_schema.py          # régénère n8n/schemas/cv_extraction.llm.json après modif du schéma source
scripts/build_test_cvs.sh            # (re)génère les CV de test PDF ; --check-only pour juste vérifier
scripts/check_api.sh                 # tests de l'API sur une base jetable (vérité terrain, 0 appel LLM)
docker compose up -d --build api     # (re)construire et démarrer l'API → http://localhost:8000/docs
curl -H "X-API-Key: $CV_API_KEY" localhost:8000/api/v1/candidates   # (après: set -a; . ./.env; set +a)
scripts/build_api_types.sh [--check] # contrat API → web/openapi.json + types TypeScript du front
scripts/check_web.sh                 # dashboard : contrat, lint, typage, tests unitaires + fumée sur la stack
docker compose up -d --build web     # (re)construire et démarrer le dashboard → http://localhost:3000
CV_ENV=test python3 scripts/evaluate.py          # évalue les sorties déjà en base (0 appel LLM) → tests/reports/
CV_ENV=test python3 scripts/evaluate.py --run    # retraite les 10 CV de test puis évalue (10 appels LLM)
CV_ENV=test python3 scripts/evaluate.py --replay # réapplique la normalisation SQL actuelle aux CV de test (0 appel LLM)
```
