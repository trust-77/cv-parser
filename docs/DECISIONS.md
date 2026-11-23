# Journal des décisions (ADR léger)

Format : contexte → décision → conséquences. Une entrée par décision structurante.

---

## ADR-001 — Déclenchement par dépôt de fichier dans un dossier
- **Contexte** : il faut un mode d'entrée simple pour un projet perso.
- **Décision** : Local File Trigger de n8n sur `data/inbox/` (monté dans le conteneur).
- **Conséquences** : nœud désactivé par défaut depuis n8n 2.0 → réactivation via `NODES_EXCLUDE` ;
  accès disque à autoriser via `N8N_RESTRICT_FILE_ACCESS_TO` ; polling recommandé sur volume Docker.

## ADR-002 — PDF uniquement en v1
- **Contexte** : réduire la complexité de départ.
- **Décision** : seuls les PDF contenant du texte sont traités. Les PDF scannés passent en `failed`.
- **Conséquences** : l'OCR est repoussé à plus tard ; il faut détecter un texte vide ou trop court.

## ADR-003 — PostgreSQL comme stockage métier
- **Contexte** : il faut des données requêtables pour l'API et le dashboard, et le profil BD du développeur s'y prête.
- **Décision** : modèle relationnel normalisé + JSONB pour le brut (texte et sortie IA).
  Base `cv_db` distincte de `n8n_db`.
- **Conséquences** : migrations SQL versionnées ; insertions en transaction depuis n8n.

## ADR-004 — Extraction par LLM structuré, pas d'agent
- **Contexte** : la tâche est une transformation texte → JSON, sans décision d'action.
- **Décision** : Information Extractor ou Basic LLM Chain + Structured Output Parser.
- **Conséquences** : coût et latence faibles, comportement plus prévisible. Les agents sont réservés à la v2 (matching).

## ADR-005 — Concurrence limitée à 2
- **Contexte** : projet perso, ressources et quotas API limités.
- **Décision** : `N8N_CONCURRENCY_PRODUCTION_LIMIT=2`.
- **Conséquences** : les dépôts massifs sont mis en file d'attente, sans perte.

## ADR-006 — Stack applicative
- **Décision** : FastAPI (seule à accéder à la BD côté application) + Next.js (consomme uniquement l'API).
- **Conséquences** : séparation claire des responsabilités ; FastAPI en lecture seule au départ.

## ADR-007 — Taxonomies en tables de référence, statuts en CHECK
- **Contexte** : les catégories (profil, compétence, niveau de langue, type de contrat) doivent être fermées,
  mais peuvent évoluer et ont besoin d'un libellé pour le dashboard.
- **Décision** : une table `ref_*` (code PK + `label_fr`) par taxonomie, référencée par FK. Les statuts internes
  du pipeline restent des `CHECK (status IN (...))`. `employment_type` = `full_time`, `part_time`, `internship`,
  `apprenticeship`, `freelance`, `other` (`internship` = stage uniquement ; ajout d'`apprenticeship` à l'étape 2b).
- **Conséquences** : ajouter une valeur = un `INSERT` dans une migration (pas d'`ALTER TYPE`) ; l'API peut lister
  les valeurs ; il faut synchroniser à la main le `enum` du JSON Schema (voir `docs/TAXONOMIES.md`).

## ADR-008 — Dates partielles : `date` + précision
- **Contexte** : les CV écrivent « 2019 », « mars 2020 » ou « 12/04/1998 ».
- **Décision** : contrat IA au format `YYYY`, `YYYY-MM` ou `YYYY-MM-DD` ; en base, la date est stockée au premier
  jour de la période, avec une colonne `*_precision` (domaine `date_precision` : `year` | `month` | `day`).
- **Conséquences** : pas de fausse précision. Les calculs utilisent `period_end_exclusive()` pour couvrir
  toute la période. Un `CHECK` impose que la date et sa précision soient nulles ou renseignées ensemble.

## ADR-009 — Une table `extraction_runs` par tentative
- **Contexte** : traçabilité (modèle, prompt, sortie brute, durées, erreurs) et retraitement explicite.
- **Décision** : `cv_documents` (le fichier, `raw_text`, statut global) et `extraction_runs` (une ligne par
  tentative, `raw_llm_output` en JSONB). Le candidat référence le run qui l'a produit (FK composite, même document).
- **Conséquences** : historique complet et comparaison possible entre versions de prompt. Retraiter = nouveau run,
  puis remplacement du candidat. Le texte brut reste sur `cv_documents` (en `text`, pas en JSONB : il est
  identique d'une tentative à l'autre).

## ADR-010 — Migrations en SQL brut, avec suivi dans `schema_migrations`
- **Contexte** : le point « Outil de migration » était à trancher.
- **Décision** : fichiers `db/migrations/NNN_name.sql` appliqués dans l'ordre, chacun dans une transaction, et qui
  s'enregistrent dans `schema_migrations` (un double passage échoue sur la PK). Les données de référence sont des
  migrations ; `db/seeds/` est réservé aux données de test.
- **Conséquences** : aucun outil supplémentaire, et le SQL reste visible et pédagogique. On réévalue Alembic à
  l'étape 7 si FastAPI en tire un bénéfice réel.

## ADR-011 — Indicateurs calculés, jamais stockés
- **Contexte** : l'âge et les années d'expérience changent avec le temps, et les déduire est un risque
  d'hallucination pour le LLM.
- **Décision** : ces indicateurs ne font pas partie du contrat IA. Ils sont calculés dans les vues `v_candidates`
  et `v_candidate_experience` (union des périodes via `range_agg`, règles détaillées dans l'ADR-013).
- **Conséquences** : valeurs toujours à jour et règles de calcul explicites, modifiables en SQL.

## ADR-012 — Le LLM extrait le brut, la normalisation est déterministe
- **Contexte** : « Extraire ≠ normaliser ». Un LLM qui normalise est difficile à auditer et à corriger.
- **Décision** : pour les compétences, le LLM renvoie le nom brut et une catégorie. Le nom normalisé vient du
  dictionnaire `skill_aliases` (nœud Code, enrichi à l'étape 6). Pour les langues, le LLM renvoie le brut et
  propose un niveau CECRL (ou `null`), que la normalisation peut corriger.
- **Conséquences** : on conserve toujours `raw_name` et `level_raw`. La qualité de la normalisation se mesure
  et s'améliore sans toucher au prompt.

## ADR-013 — Règles de calcul de l'ancienneté
- **Contexte** : « années d'expérience » est ambigu (stages ? alternance ? jobs en parallèle ? dates futures ?)
  et un 0 affiché pour un candidat sans dates serait faux.
- **Décision** : `v_candidate_experience` expose deux indicateurs, calculés sur l'**union** des périodes :
  `years_of_experience` (stages exclus, **alternance incluse** : c'est un contrat de travail) et
  `years_of_experience_incl_internships` (tout). Les deux valent **NULL** si le candidat n'a aucune expérience
  datée (inconnu ≠ zéro) ; `years_of_experience` vaut 0 si seules des périodes de stage sont datées.
  Règles des périodes : début inconnu → ignorée ; en cours → jusqu'à aujourd'hui ; fin inconnue → seulement la
  période de début ; toute période est plafonnée à aujourd'hui ; une date à précision « année » couvre l'année
  entière.
- **Conséquences** : le dashboard peut distinguer « 0 an » de « inconnu » et proposer le filtre avec/sans stages.
  Les règles sont en SQL, testées dans `db/tests/001_schema_test.sql`, et modifiables sans toucher au LLM.

## ADR-014 — L'écriture passe par une API SQL ; n8n ne fait qu'orchestrer
- **Contexte** : la validation, la normalisation, les contrôles qualité et l'insertion multi-tables doivent être
  atomiques, testables et identiques quel que soit l'orchestrateur. Dans des nœuds Code n8n, ils seraient
  difficiles à tester et non transactionnels.
- **Décision** : 4 fonctions dans `003_ingest.sql`, seules portes d'écriture du pipeline :
  `register_document` (idempotence par hash, un seul `INSERT … ON CONFLICT`), `start_extraction` (texte brut +
  seuil anti-PDF scanné), `ingest_cv` (construit ou **remplace** le candidat en une transaction) et `mark_failed`
  (retrouve le document par id d'exécution n8n). Une valeur invalide sur un champ optionnel devient `NULL` avec
  une raison → `needs_review`. Une erreur de structure lève une exception `CV001` → rollback complet.
  Le catalogue de compétences de départ (45 compétences + alias, `is_curated = true`) est dans `002`.
- **Conséquences** : n8n enchaîne des appels de fonction. Toute la logique métier est couverte par
  `db/tests/003_ingest_test.sql`. Comme le rollback efface aussi la sortie brute, n8n doit la repasser à
  `mark_failed` (nouvelle transaction) pour qu'elle reste auditable. Un document resté en `processing` après un
  crash est vu comme `duplicate` : une règle pour les traitements interrompus est à prévoir à l'étape 5.

## ADR-015 — Trois rôles au moindre privilège
- **Contexte** : n8n et l'API n'ont pas les mêmes besoins. Un compte unique « qui peut tout » ferait d'une faille
  dans l'un ou l'autre un accès complet aux données personnelles.
- **Décision** (`004_roles.sql`) :
  - `cv_owner` possède tous les objets, exécute les migrations (`SET ROLE cv_owner` à partir de `005`) et est le
    seul à pouvoir purger.
  - `cv_ingest` (n8n) a **uniquement** `EXECUTE` sur `register_document`, `start_extraction`, `ingest_cv` et
    `mark_failed`, et aucun accès direct aux tables. Ces fonctions sont en `SECURITY DEFINER`, avec le
    `search_path` figé et `pg_temp` en dernier.
  - `cv_api` (FastAPI) a `SELECT` seulement, avec des droits par colonne qui excluent `raw_text` et
    `raw_llm_output`, et `EXECUTE` sur les fonctions utilisées dans les vues (vérifiées avec les droits de
    l'appelant).
  - `PUBLIC` perd ses droits par défaut (`CONNECT`, `USAGE` du schéma, `EXECUTE` des fonctions, y compris pour
    les fonctions futures).
- **Conséquences** : les rôles sont `NOLOGIN` et sans mot de passe dans Git ; les utilisateurs qui se connectent
  seront créés à l'étape 3 depuis `.env`. L'API doit lister ses colonnes (`SELECT *` sur `cv_documents` est
  refusé). Chaque nouvelle table doit recevoir ses `GRANT` explicitement, pas de droit par défaut. Les droits sont
  testés dans `db/tests/004_roles_test.sql`.

## ADR-016 — Purge = pierre tombale qui garde le hash
- **Contexte** : droit à l'effacement et durée de conservation limitée. Si on supprime tout, le hash disparaît :
  un PDF purgé encore présent dans un dossier serait réingéré au prochain dépôt.
- **Décision** : `purge_candidate(document_id)` supprime le candidat (et ses tables filles en cascade), efface
  `raw_text`, `file_name`, `raw_llm_output` et les messages d'erreur, et passe le document en `purged`. Seul le
  SHA-256 reste : il ne permet pas de reconstituer le CV et bloque la réingestion. Une contrainte `CHECK` garantit
  qu'un document `purged` est vide. Les documents à échéance (2 ans) sont listés dans la vue `v_retention_due`.
  La fonction est réservée à `cv_owner`.
- **Conséquences** : la purge du fichier PDF et de l'historique n8n reste hors base (étapes 3 et 5).
  Retraiter un document purgé est impossible par construction.

## ADR-017 — LLM : Google Gemini 3.5 Flash-Lite
- **Contexte** : la machine de développement (7,6 Go de RAM, 4 cœurs, pas de GPU) ne peut pas faire tourner
  un modèle local capable d'extraire un CV en un temps raisonnable, à côté de n8n et PostgreSQL.
- **Décision** : petit modèle cloud rapide, **Gemini 3.5 Flash-Lite**, via le nœud n8n *Google Gemini Chat
  Model*. La credential `googlePalmApi` (id fixe `geminiApi`) est créée depuis `GEMINI_API_KEY` (`.env`) par
  `scripts/n8n_import_credentials.sh`. Température 0 (CLAUDE.md : 0 à 0,2).
- **Conséquences** : le texte du CV part chez Google. Tant que les CV sont fictifs, cela ne pose pas de
  problème. **Avant tout vrai CV**, vérifier les conditions en vigueur de l'API : l'offre gratuite peut
  réutiliser les contenus envoyés pour améliorer les produits Google, l'offre payante non. Il faut donc une
  facturation activée. L'identifiant exact du modèle sera vérifié dans la liste du nœud à l'étape 4.
  `extraction_runs.llm_provider/llm_model` tracent ce choix pour chaque CV.

## ADR-018 — Hash et déplacement des fichiers : nœud Code avec `crypto`/`fs` (option B)
- **Contexte** : n8n n'a pas de nœud « déplacer/supprimer un fichier » (`WORKFLOW.md` §6).
- **Décision** : `NODE_FUNCTION_ALLOW_BUILTIN=crypto,fs,path`. Un nœud Code calcule le SHA-256 sur le buffer
  binaire (`this.helpers.getBinaryDataBuffer`) et déplace le fichier (`fs.renameSync`). Execute Command reste
  exclu. n8n est figé en **2.43.8**.
- **Vérifié à l'étape 3** : en mode *task runner internal* (par défaut en 2.x), le runner JS reçoit bien la
  variable. Un PDF déposé dans `inbox/` a été détecté (polling), lu, haché, déplacé dans `processed/` en
  ~6 s, avec un hash identique à `sha256sum` sur l'hôte.
- **Conséquences** : tout nœud Code a accès à `fs`, ce qui contourne `N8N_RESTRICT_FILE_ACCESS_TO`. C'est
  acceptable sur une instance locale à un seul utilisateur. **Règle** : `fs` ne s'utilise que dans les nœuds
  dédiés aux fichiers, et uniquement sous `/data/cvs`. Si l'instance devient partagée, passer à l'option D
  (service dédié).

## ADR-019 — Docker rootless : accès à `./data` par le groupe
- **Contexte** : la machine utilise Docker **rootless**. L'utilisateur `node` du conteneur (uid 1000) y
  correspond à un uid hôte non privilégié (100999), qui ne peut pas écrire dans `./data`. Le premier essai de
  déplacement a échoué avec `EACCES`.
- **Décision** : `group_add: ["0"]` sur n8n. Le gid 0 du conteneur correspond au groupe de l'utilisateur hôte,
  propriétaire de `./data/*` (droits 775). Déplacer ou supprimer un fichier ne demande que le droit d'écriture
  sur les dossiers.
- **Alternatives écartées** : n8n en root dans le conteneur (ce serait un vrai root sur un Docker classique),
  `chmod 777` (dossiers de données personnelles), ACL avec l'uid remappé (non portable).
- **Conséquences** : les fichiers déplacés gardent leur propriétaire hôte. Sur un Docker classique (rootful),
  l'utilisateur hôte doit avoir l'uid 1000 (sinon, adapter les droits de `./data`).

## ADR-020 — Environnement reproductible depuis zéro
- **Décision** :
  - `db/init/00_init.sh` crée `n8n_db` (propriété de l'utilisateur n8n, `CONNECT` retiré à `PUBLIC`) et
    `cv_db`, applique les migrations et crée les utilisateurs de connexion `cv_n8n` (∈ `cv_ingest`) et
    `cv_api_user` (∈ `cv_api`).
  - `scripts/migrate.sh` applique ensuite les nouvelles migrations.
  - `scripts/n8n_import_credentials.sh` crée les credentials n8n avec des **ids fixes**, pour que les
    workflows exportés soient portables.
  - Les healthchecks signifient « prêt » : `cv_db` migrée côté base, `/healthz/readiness` côté n8n
    (`/healthz` répond déjà pendant les migrations de n8n).
  - Aucun port PostgreSQL n'est publié, et n8n n'écoute que sur `127.0.0.1`.
- **Conséquences** : `docker compose down -v && docker compose up -d --wait && scripts/n8n_import_credentials.sh`
  reconstruit tout en ~40 s (vérifié). `.env` est la seule chose à sauvegarder, en particulier
  `N8N_ENCRYPTION_KEY`.

## ADR-021 — Le contrat IA est lu par n8n à chaque exécution
- **Contexte** : le prompt et le schéma sont versionnés dans le dépôt. Si on les copiait dans le workflow, deux
  versions pourraient diverger sans qu'on le voie.
- **Décision** : `n8n/prompts/` et `n8n/schemas/` sont montés en lecture seule sur `/contract`, autorisé dans
  `N8N_RESTRICT_FILE_ACCESS_TO`. Le workflow lit le prompt et `cv_extraction.llm.json` à chaque exécution. Le
  champ « JSON Schema » du Structured Output Parser accepte une expression. Le nœud *Config* choisit
  `prompt_file` ; `prompt_version` (nom du fichier) et `schema_version` (`$id` du schéma) sont passés à
  `start_extraction`. **Un prompt déjà utilisé ne se modifie plus**, on crée `vN+1` (`n8n/prompts/README.md`).
- **Conséquences** : modifier le contrat ne demande ni réimport ni redémarrage. Le premier correctif de prompt
  (v1 → v2) l'a montré : un exemple tiré des données (« Antananarivo ») biaisait la règle qu'il illustrait.
  Autres réglages : Basic LLM Chain + Structured Output Parser (instructions de format dans le prompt, validation
  Zod), Gemini à T° 0 et `maxOutputTokens` = 8192 (le défaut de 2048 risquait de tronquer un CV complet).

## ADR-022 — Workflows versionnés sans données d'instance
- **Contexte** : `n8n export:workflow` inclut le projet propriétaire (**nom et email** de l'utilisateur n8n),
  des ids de version et des horodatages. Ce sont des données personnelles, et cela crée du bruit dans Git à
  chaque export.
- **Décision** : `scripts/n8n_export_workflows.sh` ne garde que la définition (`id`, `name`, `nodes`,
  `connections`, `settings`, `active`…) dans `n8n/workflows/<name>.json`. `scripts/n8n_import_workflows.sh`
  réimporte (mêmes ids), publie les workflows actifs et redémarre n8n.
- **Conséquences** : un environnement neuf se reconstruit entièrement depuis le dépôt et `.env`
  (credentials puis workflows). Après chaque modification dans l'interface, il faut lancer l'export.

## ADR-023 — Robustesse : tout fichier finit rangé, tout document finit avec une raison
- **Décision** :
  - **Ordre** : `register_document` **avant** l'extraction du texte. Le PDF est relu juste après (le nœud
    Postgres ne transmet pas le binaire), si bien qu'un PDF illisible est connu en base (`unreadable_pdf`).
  - **Deux niveaux d'erreur.** Les sorties d'erreur des nœuds à risque (extraction PDF, LLM, `ingest_cv`)
    appellent `mark_failed` avec une raison précise et la sortie brute. Le workflow `cv_ingest_error`
    (Error Trigger → `mark_failed(execution.id)` → `failed/`) rattrape l'imprévu. Un double appel est sans
    effet : le second `mark_failed` ne renvoie aucune ligne.
  - **LLM** : *Retry On Fail* (3 essais, 5 s) contre les erreurs d'API et les limites de débit ; auto-fix du
    parser (le modèle doit aussi être branché sur le parser).
  - **Fichiers** : `processed/<document_id>_<nom>` ou `failed/<document_id>_<nom>`. Le préfixe évite
    l'écrasement entre deux `cv.pdf` et permet de retrouver le fichier à la purge. Doublons et documents purgés :
    le fichier est supprimé.
  - **`005_robustness.sql`** : un document en `processing` depuis plus de 30 min (crash de n8n) est repris par
    `register_document`, et son run fantôme est clos en `failed` (« stale »). `mark_failed` renvoie
    `(document_id, file_name)`, ce qui a imposé `DROP` + `CREATE` + `GRANT`.
- **Vérifié** : `scripts/e2e_check.sh` (2 CV en parallèle, doublon, PDF scanné, PDF corrompu, document purgé)
  et, à la main, le workflow d'erreur (prompt introuvable) et l'échec du LLM (modèle inexistant).
  **Non exercés** : l'auto-fix (le modèle n'a jamais produit de JSON invalide) et l'erreur `CV001` de
  `ingest_cv` (le parser bloque en amont ce qui la provoquerait).
- **Pièges n8n 2.x rencontrés** :
  - un workflow d'erreur doit être **publié**, sinon : « is not active and cannot be executed » ;
  - un workflow **ouvert dans l'éditeur** se sauvegarde automatiquement et peut écraser un import fait par la
    CLI : on ferme l'onglet avant d'importer, et on vérifie ce qui a réellement tourné (`extraction_runs`).

## ADR-024 — Textes sur une seule ligne, URL sans espace, rejeu sans LLM
- **Contexte** : le LLM recopie les retours à la ligne de la mise en page PDF. En base, des URL étaient coupées
  (`linkedin.com/in/patrick-delmas-⏎exemple`), ainsi que des périodes et des noms d'établissement : 13 valeurs
  sur les 10 CV de test. L'évaluation, qui compare à espaces normalisés, ne le voyait pas.
- **Décision** (`006_text_normalization.sql`) :
  - `ingest_text` met **tout texte sur une ligne** : toute suite d'espaces (retour à la ligne, tabulation,
    espace insécable) devient une espace. Un mot coupé par un trait d'union en fin de ligne est recollé en
    gardant le trait d'union (« auto-⏎entrepreneur » → « auto-entrepreneur »).
  - `ingest_url` (nouvelle) retire **toutes** les espaces d'une URL.
  - La normalisation reste en SQL, dans `ingest_cv` (ADR-012) : la sortie brute du LLM est conservée telle quelle.
  - `replay_extraction(document_id)`, réservée à l'administrateur, **réapplique la normalisation actuelle**
    (règles, catalogue) à la dernière sortie LLM stockée, sans appel LLM. Elle crée un run qui pointe vers le
    run LLM d'origine (`replay_of_run_id`, clé étrangère composite pour rester dans le même document ; CHECK :
    pas d'exécution n8n ni de tokens).
- **Conséquences** :
  - les descriptions à puces deviennent une seule ligne (« • a • b ») : acceptable en v1 ;
  - `ingest_cv` est recopiée en entier dans 006, car une migration SQL remplace une fonction entière (ADR-010).
    Le diff avec 003 se limite aux 4 champs URL.
- **Vérifié** : 32 tests SQL ; `evaluate.py --replay` fait passer les valeurs avec retour à la ligne de 13 à 0.

## ADR-025 — Catalogue de compétences enrichi à partir des seuls CV fictifs
- **Décision** (`007_skill_catalogue.sql`) : les 26 compétences non curées des CV de test deviennent curées,
  avec leur catégorie revue, et 17 alias sont ajoutés (`microsoft excel` → `excel`, `powerbi` → `power bi`…).
  Une compétence existante est mise à jour (`ON CONFLICT … DO UPDATE`). Les compétences du vrai CV du
  développeur ne servent **pas** de source : elles restent non curées.
- **Conséquences** :
  - pour une compétence curée, la catégorie en base vient du **catalogue**, plus du LLM. L'écart « catégorie de
    compétence » (97 %) n'affecte donc plus les données servies ;
  - l'évaluation porte sur la sortie brute : enrichir le catalogue ne gonfle pas les scores ;
  - le catalogue grandira par migrations successives, puis par `replay_extraction` sur les CV existants.

## ADR-026 — Tokens : mesurés par l'évaluation, pas par le pipeline (v1)
- **Contexte** : dans n8n 2.43, une expression `$('Nœud')` ne lit que la sortie `main` d'un nœud
  (`workflow-data-proxy.js`). Le sous-nœud Gemini n'écrit l'usage (`tokenUsage`) que sur sa sortie
  `ai_languageModel`, et la chaîne LLM ne le transmet pas. Le flux principal ne peut donc pas passer les tokens à
  `ingest_cv` (`p_metrics`).
- **Options écartées** :
  - appeler l'API Gemini par HTTP Request (on aurait `usageMetadata`, mais on perdrait l'output parser et
    l'auto-fix : changement d'architecture, ADR-004) ;
  - faire relire `n8n_db` par un job (couplage au format interne de n8n, données purgées après 7 jours).
- **Décision** : `input_tokens`, `output_tokens` et `llm_duration_ms` restent `NULL` en v1.
  `scripts/evaluate.py` lit l'usage dans `n8n_db.execution_data` (format *flatted*, décodé par la bibliothèque
  livrée avec n8n) et le publie dans le rapport.
- **Conséquences** : coût mesuré sur le jeu de test (≈ 5 850 tokens en entrée et 1 170 en sortie par CV avec le
  prompt v3), pas en production. À revoir si le dashboard doit afficher un coût.

## ADR-027 — Pas de table d'alias de niveaux de langue (v1)
- **Contexte** : la roadmap prévoyait de normaliser les niveaux de langue de façon déterministe.
- **Décision** : pas de table d'alias. Le prompt contient la grille (courant = C1…), l'évaluation mesure
  99 à 100 % sur les langues, et `level_raw` est toujours conservé.
- **Conséquences** : moins de code. Si l'évaluation révèle des erreurs de niveau, une table d'alias appliquée
  à `level_raw` (puis `replay_extraction`) corrigera sans appel LLM.

## ADR-028 — Évaluer un LLM : une seule passe ne suffit pas à comparer deux prompts
- **Constat** : même à température 0, Gemini n'est pas strictement déterministe. Au premier passage, v3 a
  commis 4 erreurs **dans des rubriques qu'il ne modifiait pas** (pays et code langue de cv_10, date d'une
  certification de cv_08). Au second passage des 2 CV concernés, il n'en a commis aucune.
- **Décision** :
  - un changement de prompt doit être **ciblé** ; on vérifie qu'il corrige les erreurs visées et qu'aucune
    erreur **reproductible** n'apparaît ;
  - une erreur isolée hors du périmètre modifié est d'abord rejouée sur le seul CV concerné (1 appel) avant
    d'être attribuée au prompt ;
  - les rapports gardent la première passe telle quelle : on ne retient pas seulement le meilleur résultat.
- **Conséquences** : sur 10 CV, une différence de moins de 1 % entre deux prompts n'est pas significative.
  Un vrai comparatif demanderait plusieurs passes ou plus de CV, au prix de plus d'appels.
- **Second passage complet de v3** (étape 8, pour alimenter le dashboard) : mêmes scores que le premier, et les
  3 erreurs de cv_10 (pays « Madagascar », code langue `mg`) **se reproduisent**. 2 passages v3 sur 3 les
  commettent : c'est une faiblesse de v3 sur ce CV, pas du bruit. La certification de cv_08 était, elle, du
  bruit. À traiter par un prompt v4, ciblé, si on y revient.
- **Prompt v4** (étape 8c) : 2 passages complets, **0 erreur sur les rubriques principales dans les deux**. La
  faiblesse de cv_10 est corrigée de façon stable. Réserve honnête : la table de codes de langue ajoutée à v4
  (« malgache / Malagasy = mg »…) est une connaissance générale, mais elle cible directement l'erreur observée.
- **Limite** : le score mesuré est un **plafond optimiste**. Les CV de test sont des PDF propres, générés, avec
  des sections nettes ; de vrais CV (mises en page créatives, langues mêlées) seront plus difficiles.

## ADR-029 — API : SQL direct avec psycopg 3, sans ORM, sans Alembic
- **Contexte** : l'API ne fait que lire. Les indicateurs sont déjà calculés dans les vues (ADR-011, ADR-013),
  l'écriture passe par les fonctions SQL (ADR-014), et les droits par colonne interdisent `SELECT *` sur
  `cv_documents` et `extraction_runs` (ADR-015).
- **Décision** :
  - FastAPI + Pydantic v2 ; requêtes SQL écrites à la main, regroupées dans `api/app/queries.py`, avec
    psycopg 3 et un pool de connexions. Les fragments SQL sont des constantes, les entrées passent toujours
    en paramètres ; `%` et `_` saisis dans une recherche sont échappés.
  - Connexion en `cv_api_user` (rôle `cv_api`). Chaque session est ouverte avec
    `default_transaction_read_only=on`, l'isolation `repeatable read` (le total et la page d'une liste viennent
    du même instantané) et `statement_timeout` = 5 s. La lecture seule est donc garantie **deux fois par la
    base** : par les droits du rôle et par la session.
  - **Pas d'Alembic** : l'API ne possède pas le schéma. Les migrations restent en SQL (ADR-010).
  - Dépendances figées sur des versions publiées depuis plus d'un mois ; image `python:3.12-slim`, utilisateur
    non root, système de fichiers en lecture seule, aucune capability Linux.
- **Conséquences** : chaque requête liste ses colonnes et la résolution d'alias de compétences est réécrite en
  SQL (`normalize_skill_name` n'est pas accordée à `cv_api`). Les modèles Pydantic (`schemas.py`) sont le
  contrat OpenAPI.
- **Piège rencontré** : sans `target`, `docker build` construit la **dernière** étape du Dockerfile. Le service
  a d'abord démarré l'étape `test` (pytest) au lieu de l'API. `docker-compose.yml` nomme donc la cible
  `runtime`.

## ADR-030 — Contrat de l'API v1 et authentification par clé
- **Décision** :
  - Préfixe `/api/v1`. Endpoints : `GET /candidates` (liste), `GET /candidates/{id}` (fiche complète),
    `GET /stats/overview` (tableau de bord), `GET /taxonomies` (libellés des filtres). `GET /health`, `/docs`
    et `/openapi.json` sont publics : ils n'exposent aucune donnée personnelle.
  - **Clé d'API** dans l'en-tête `X-API-Key` (variable `CV_API_KEY` de `.env`). Comparaison à temps constant
    (`secrets.compare_digest`), réponse 401. L'API **refuse de démarrer** avec une clé de moins de 32 caractères
    (par exemple `change-me`). Next.js (étape 8) l'utilisera côté serveur : le navigateur ne la verra jamais.
  - Pagination `page` / `page_size` (100 au plus) avec `total` et `pages`, par `OFFSET`. Une pagination par
    curseur ne se justifie pas pour quelques centaines de CV.
  - Filtres de la liste : `q`, `profile_category` (OU), `skill` (ET, alias résolus : `js` = `javascript`),
    `language` + `min_level`, `min_years`, `status`. Tris : réception, nom, ancienneté.
  - Les dates partielles gardent le format du contrat IA (`2019`, `2020-03`) : on n'affiche jamais une fausse
    précision (ADR-008).
  - Les documents en échec ou purgés n'ont pas de candidat : ils n'apparaissent que dans
    `documents_by_status`.
- **Conséquences** : une seule clé partagée, sans notion d'utilisateur ni de droits fins. Cela suffit pour une
  API locale (écoute sur `127.0.0.1`) consommée par un seul front. Une authentification par utilisateur sera à
  prévoir si le dashboard s'ouvre à plusieurs personnes.
- **Vérifié** : `scripts/check_api.sh` lance 60 tests sur une base jetable, alimentée par les 10 JSON de vérité
  terrain via l'API d'ingestion SQL, sans appel LLM. Ils couvrent la clé, les droits de la base, la pagination,
  les filtres, les fiches comparées à la vérité terrain et la cohérence des statistiques.

## ADR-031 — Dashboard Next.js : rendu serveur, clé côté serveur, types générés depuis l'API
- **Décision** :
  - **Next.js 16** (App Router, TypeScript strict, Tailwind CSS 4) servi par un conteneur `web` (sortie
    `standalone`, non root, système de fichiers en lecture seule).
  - **Les pages sont des composants serveur.** Elles appellent l'API avec la clé (`src/lib/api.ts`, marqué
    `server-only` : le build échoue si un composant client l'importe). Le navigateur ne reçoit que du HTML et
    les chiffres des graphiques. Il ne parle jamais à FastAPI.
  - **L'URL est l'état** : les filtres de la liste forment un `<form method="get">`. Une vue filtrée se partage
    et se recharge, sans bibliothèque d'état ni JavaScript pour filtrer. Les paramètres invalides de l'URL sont
    écartés avant l'appel à l'API (`src/lib/query.ts`).
  - **Contrat** : `scripts/build_api_types.sh` génère `web/openapi.json` depuis le code FastAPI, puis les types
    TypeScript (`openapi-typescript`). `--check` échoue si l'API a changé sans que le front suive.
  - **Graphiques : Recharts** (composants client, SVG), avec un tableau de valeurs pour chaque graphique. Les
    valeurs « inconnu » sont affichées en gris, jamais cachées (part d'âges inconnus en évidence).
  - `cache: "no-store"` : un CV peut arriver à tout moment.
  - Pas d'écran de chargement global (`loading.tsx`). Avec lui, la réponse part en streaming avec le statut
    200 et `notFound()` ne peut plus renvoyer 404.
- **Outillage** : Node 20.12 sur l'hôte est trop ancien pour l'outillage. Tout tourne dans `node:22.23.4-alpine3.24`
  (images `test` et `runtime`). Trois écarts aux « dernières versions », tous forcés :
  - **npm 11.21.1** : npm 10.9.9, livré avec Node 22, plante (`Cannot read properties of null (reading 'edgesOut')`)
    sur les dépendances optionnelles de Vitest ;
  - **ESLint 9** : les plugins de `eslint-config-next` 16 ne déclarent pas encore ESLint 10 ;
  - **TypeScript 5.9** : TypeScript 7 (compilateur réécrit) n'est pas encore pris en charge par
    `openapi-typescript`.
- **Vérifié** : `scripts/check_web.sh` lance 17 contrôles :
  - contrat API–front ;
  - lint sans avertissement, typage strict et 38 tests unitaires ;
  - tests de fumée HTTP : authentification, en-têtes de sécurité, données identiques à l'API, 404, aucune fuite
    de secret.
  Le rendu a été contrôlé par captures Chrome headless, y compris l'API coupée (message neutre, aucun détail
  technique envoyé au navigateur).

## ADR-032 — Accès au dashboard : HTTP Basic vérifié par le proxy Next.js
> **Remplacée par l'ADR-033** (étape 8b) : page de connexion et session signée.

- **Contexte** : la clé protège l'API, mais le dashboard affiche les mêmes données personnelles.
- **Décision** : `src/proxy.ts` (« middleware » avant Next 16) s'exécute **avant** toute page. Sans en-tête
  `Authorization: Basic` valide, il répond 401 avec `WWW-Authenticate: Basic`, et le navigateur affiche sa
  fenêtre de connexion. La page n'est jamais rendue, et l'API n'est donc jamais appelée. Identifiants dans `.env`
  (`DASHBOARD_USER`, `DASHBOARD_PASSWORD`).
  - **Fermé par défaut** : mot de passe absent ou de moins de 16 caractères → 503, jamais un dashboard ouvert.
  - Comparaison à temps constant, sur le nom **et** le mot de passe (pas de court-circuit).
  - Le `matcher` exclut seulement `_next/static`, `_next/image`, `favicon.ico` et `/healthz` (sans données).
  - Fonctions pures dans `src/lib/basic-auth.ts`, testées avec le proxy lui-même (401, passage, 503).
- **Limites** : Basic n'est qu'un encodage (base64) : sur un réseau, il faut HTTPS. Il n'y a pas de
  déconnexion (le navigateur garde les identifiants jusqu'à sa fermeture) et un seul compte. Cela suffit pour
  un dashboard local (`127.0.0.1`). Pour plusieurs utilisateurs, il faudrait de vraies sessions (Auth.js).

## ADR-033 — Page de connexion et session signée (remplace HTTP Basic)
- **Contexte** : la fenêtre HTTP Basic du navigateur ne se stylise pas et n'a pas de déconnexion.
- **Décision** :
  - Une page `/login` (formulaire classique) poste vers `POST /auth/login`, une route Next et non une
    *Server Action* : elle marche sans JavaScript et se teste avec `curl`.
  - **Session sans stockage côté serveur** : le cookie `cvp_session` contient `{user, iat, exp}` encodé en
    base64url, suivi d'une **signature HMAC-SHA256** avec `SESSION_SECRET` (Web Crypto, sans dépendance).
    Modifier un caractère casse la signature ; changer `SESSION_SECRET` déconnecte tout le monde.
  - Cookie `HttpOnly` (illisible par JavaScript), `SameSite=Strict`, durée de 8 h, `Secure` dès que le site
    est servi en HTTPS.
  - Le **proxy** (`src/proxy.ts`) vérifie la session avant chaque page. Sans session, il redirige (307) vers
    `/login?next=<page demandée>`, qui renvoie sur cette page après connexion. `next` n'accepte qu'un chemin
    du site (`safeNext`), sinon la page de connexion deviendrait une **redirection ouverte** utile au phishing.
  - **CSRF** : connexion et déconnexion n'acceptent que des requêtes POST dont l'en-tête `Origin` est le site
    lui-même (403 sinon). La déconnexion est un POST, jamais un lien.
  - **Force brute** : 5 échecs au plus par fenêtre glissante de 5 min, plus 400 ms de délai par échec. Même
    message pour un identifiant ou un mot de passe faux. Le compteur est global, pas par IP : sans proxy
    inverse, l'IP cliente n'est pas fiable (`X-Forwarded-For` se falsifie).
  - **Fermé par défaut** : mot de passe de moins de 16 caractères ou secret de moins de 32 → 503.
- **Conséquences** : un bouton de déconnexion, une session qui expire. Le compteur en mémoire ne vaut que pour
  un seul processus ; plusieurs instances demanderaient un stockage partagé.
- **Piège rencontré** : une redirection émise par le proxy doit avoir une URL **absolue**. Un `Location`
  relatif y provoque une erreur 500 (« Invalid URL »), alors qu'il est accepté dans une route.
- **Piège rencontré (après livraison)** : toute connexion réelle répondait **403 Forbidden**. L'en-tête
  `Referrer-Policy: no-referrer` (étape 8) fait envoyer **`Origin: null`** par le navigateur sur un POST de
  formulaire (spécification Fetch). Le contrôle CSRF le refusait donc. Les tests `curl` ne l'avaient pas vu,
  car ils fabriquaient eux-mêmes un `Origin` correct. Corrections :
  - `Referrer-Policy: same-origin`, qui garantit toujours qu'aucune URL ne fuit vers un autre site ;
  - si `Origin` vaut `null`, on accepte aussi `Sec-Fetch-Site: same-origin`, un en-tête posé par le navigateur
    et infalsifiable par une page ;
  - `check_web.sh` envoie désormais les en-têtes d'un vrai navigateur.
  **Leçon** : un test qui fabrique ses propres en-têtes vérifie le serveur, pas le parcours de l'utilisateur.
  Le parcours a été rejoué dans Chrome (formulaire rempli et soumis).
- **Vérifié** : tests unitaires (session, falsification, expiration, redirections, CSRF, limitation, proxy) ;
  `scripts/check_web.sh` (parcours complet de connexion avec `curl`, attributs du cookie, déconnexion) ;
  connexion réelle dans Chrome.

## ADR-034 — Interface v2 : identité visuelle, graphiques interactifs, filtres instantanés
- **Identité** :
  - logo « feuille analytique » (les lignes d'un CV deviennent un graphique), choisi parmi 3 concepts,
    en SVG (`components/Logo.tsx`, `app/icon.svg`) ;
  - polices « gothic » américaines sous licence OFL, **auto-hébergées** (Fontsource, aucun appel externe) :
    League Gothic pour les titres et le logotype, Libre Franklin (héritière de Franklin Gothic) pour le texte ;
  - barre de navigation fixe, translucide, avec le lien actif et la déconnexion.
- **Graphiques**, selon une méthode de visualisation explicite :
  - **une seule couleur** pour une série nominale (profils, compétences), avec des barres triées et la
    valeur en bout de barre ;
  - **une rampe d'une seule teinte**, du clair au foncé, pour les catégories ordonnées (âges, ancienneté,
    niveaux de langue), **validée par script** (clarté monotone, écarts visibles, contraste) ;
  - **gris = inconnu**, toujours affiché et étiqueté ;
  - les 7 niveaux CECRL sont regroupés en A / B / C / natif : au-delà d'environ 7 couleurs, les classes
    voisines se confondent. Le détail reste dans l'infobulle et sur la fiche ;
  - infobulle qui met la valeur en avant (nombre et part du total) ;
  - **clic pour filtrer** : profil, compétence, langue ou expérience ouvre la liste filtrée ;
  - légende à bascule (boutons `aria-pressed`) ;
  - un tableau de repli dont les libellés sont des liens, ce qui rend le filtrage accessible au clavier ;
  - pas de grille en pointillés ; écart de 2 px entre segments empilés.
- **Filtres de la liste** :
  - panneau latéral fixe ; mise à jour **instantanée** de l'URL (300 ms après la dernière frappe) ;
  - les anciens résultats restent visibles, estompés, pendant le chargement ;
  - **tout fonctionne sans JavaScript** : vrai formulaire GET, pastilles qui sont des cases à cocher et des
    boutons radio, étiquettes de filtres actifs qui sont des liens ;
  - compétences en étiquettes avec **autocomplétion** (motif ARIA *combobox*). La liste vient du nouvel
    endpoint `GET /api/v1/skills` (compétences présentes, nombre de candidats, recherche dans les alias),
    chargé côté serveur : le navigateur n'appelle jamais l'API ;
  - colonnes triables (`aria-sort`), pagination numérotée.
- **Conséquences** : `min_years=0` signifie désormais « sans minimum » (début du curseur). Le mode sombre n'est
  pas couvert. Il demanderait des teintes revalidées sur fond sombre, pas une simple inversion.
- **Vérifié** : 74 tests unitaires ; 65 tests d'API ; `scripts/check_web.sh` (28 contrôles) ; Chrome
  piloté par le protocole DevTools pour les captures avec session et un scénario de filtres (pastille,
  autocomplétion, recherche avec attente de frappe et focus conservé, retrait d'une étiquette).

## ADR-035 — Deux environnements : production et test
> **Remplacée par l'ADR-037** (le jour même) : un environnement unique et un script de remise à zéro.

- **Contexte** : à partir de l'étape 8c, la production reçoit de vrais dépôts. Les outils de test
  (`e2e_check.sh`, `evaluate.py --run`) effacent des documents et injectent des CV fictifs : ils ne doivent
  jamais y toucher.
- **Décision** : **un seul fichier Compose, deux configurations.** C'est le principe des environnements en
  entreprise (mêmes images, configuration différente), en miniature sur une machine.

  | | Production | Test |
  |---|---|---|
  | Configuration | `.env` (`CV_ENV=prod`) | `.env.test` (`CV_ENV=test`, secrets propres, généré par `scripts/test_env.sh init`) |
  | Projet Compose (volumes, réseau) | `cv-parser` | `cv-parser-test` |
  | Ports | 3000 / 8000 / 5678 | 3001 / 8001 / 5679 |
  | Dossiers surveillés | `./data` | `./data-test` |
  | Images | `cv-parser-*:prod` | `cv-parser-*:test` |

  - `scripts/lib/env.sh` choisit l'environnement (`CV_ENV`, production par défaut). Il vérifie que le
    fichier chargé déclare bien le même environnement, et fournit `dc` (Compose sur cet environnement).
  - **Garde-fous** : `e2e_check.sh` et `evaluate.py` refusent la production (code de sortie 3).
    `check_web.sh`, qui ne fait que lire, tourne sur les deux.
  - Le réseau n'a plus de nom fixe (`cvnet` aurait mélangé les deux environnements). Les images de tests
    unitaires sont étiquetées `:ci`, car `:test` est désormais l'image de l'environnement de test.
  - Dashboard : badge **TEST** sur toutes les pages, et un cookie de session par environnement
    (`cvp_session_test`), car les cookies ignorent le port.
  - L'environnement de test ne démarre qu'à la demande (`scripts/test_env.sh up|stop|destroy`), à cause de
    la mémoire de la machine (7,6 Go).
- **Ce qui manque par rapport à une entreprise** : des machines séparées, une CI qui lance les tests à chaque
  modification, les sauvegardes et la supervision.

## ADR-036 — Une plateforme en français : codes techniques en base, phrases dans le dashboard
- **Contexte** : les raisons « À vérifier » s'affichaient telles que la base les écrit
  (`quality: no email nor phone`), et le LLM rédigeait ses remarques en anglais.
- **Décision** :
  - la base garde des **codes stables en anglais**, un journal technique qu'on peut rechercher et auditer ;
  - le dashboard les **traduit** (`web/src/lib/reasons.ts`, testé sur chaque format produit par `ingest_cv`).
    Un chemin comme `experiences[1].start_date` devient « Expérience n° 2 › date de début ». Une raison
    inconnue s'affiche telle quelle, jamais masquée, et le code reste en infobulle ;
  - le prompt v4 demande des remarques **en français** ;
  - les réponses émises avant tout rendu de page (proxy, routes de connexion) sont des pages HTML en
    français, avec leur code HTTP conservé (401, 403, 503).
- **Conséquences** : un nouveau format de raison dans la base demande sa traduction dans `reasons.ts`, et le
  test le rappelle.

## ADR-037 — Un environnement unique, et une remise à zéro en une commande
- **Contexte** : projet personnel, avec des CV fictifs construits par le développeur. Revenir à zéro n'importe
  quand est acceptable. Un second environnement coûtait de la mémoire et de la complexité.
- **Décision** :
  - l'environnement de test (ADR-035) est supprimé : `.env.test`, `data-test/`, volumes, badge, cookie dédié ;
  - **`scripts/reset.sh`** vide la plateforme :
    - il affiche le bilan, demande de taper `VIDER` (ou `--yes`) et refuse si un CV est en cours de traitement ;
    - il supprime documents et candidats (`TRUNCATE … RESTART IDENTITY CASCADE`), historique d'exécutions n8n
      (qui contient le texte des CV) et fichiers de `inbox/`, `processed/`, `failed/` ;
    - il **demande** s'il faut aussi supprimer les compétences créées automatiquement (non curées). Elles sont
      gardées par défaut : elles conservent la catégorie choisie par l'IA pour les CV suivants. En mode non
      interactif, `--yes` les garde et `--yes --delete-skills` les supprime. Le catalogue curé n'est jamais proposé
      à la suppression ;
    - il garde le schéma, le catalogue curé, les workflows, les identifiants et `.env` ;
  - `e2e_check.sh` et `evaluate.py --run|--replay` ne touchent toujours qu'aux CV de test (repérés par leur
    SHA-256), mais **demandent confirmation**, car ils ajoutent ces CV au dashboard.
- **Où est la robustesse ?** Dans les tests qui tournent sur des **conteneurs jetables** (`check_db.sh`,
  `check_api.sh`, et les tests unitaires de `check_web.sh`), pas dans un second environnement.
- **Risque résiduel** : une migration ratée touche directement les données. Pour des CV à conserver, faire un
  `pg_dump` avant chaque migration.
- **Pièges rencontrés** :
  - `docker compose exec` lit l'entrée standard et avalait la réponse à la question de confirmation (`</dev/null`) ;
  - la partie destructive a été testée sur une pile jetable (`COMPOSE_PROJECT_NAME`, `CV_DATA_DIR`), jamais sur
    les données réelles.

## ADR-038 — Traiter les CV « à vérifier » depuis le dashboard
- **Décision** :
  - page **« À traiter »**, avec un compteur dans la barre de navigation :
    - « À vérifier » : **Valider** (le statut passe à `done`, `reviewed_at` est renseigné et les raisons sont
      gardées comme « points vérifiés ») ou **Supprimer** ;
    - « En échec » : consultation seule. Le fichier reste dans `data/failed/`, la raison est traduite en français ;
  - **Supprimer** est définitif (base et PDF), sans pierre tombale : le même fichier redéposé est retraité. Il
    est possible depuis la page « À traiter » et depuis toute fiche traitée. La confirmation se fait **dans la
    page** (`<details>`), jamais avec `alert()` ;
  - **Base** (`008_document_review.sql`) : `approve_document` et `delete_document`, en `SECURITY DEFINER`,
    erreurs `CV404` et `CV409`. `cv_api` reçoit `EXECUTE` sur ces **deux fonctions seulement**, et toujours
    aucun `UPDATE` ni `DELETE` sur les tables ;
  - **API** :
    - `GET /documents` ; `POST /documents/{id}/approve` ; `DELETE /documents/{id}` ;
    - seules ces deux actions ouvrent une transaction en écriture (`SET TRANSACTION READ WRITE`), toutes les
      autres sessions restent en lecture seule ;
    - le PDF est effacé **après** la validation en base (`commit`), et seulement s'il se trouve dans
      `processed/` : un nom piégé comme `../evil.pdf` est refusé ;
    - le conteneur `api` monte `./data` (groupe 0, comme n8n, ADR-019) ;
  - **Dashboard** : formulaires POST vers `/actions/documents/<id>/approve|delete`, protégés par la session et
    le contrôle d'origine. Le serveur Next appelle l'API avec la clé. Après l'action, redirection vers la page
    d'origine avec un message de confirmation (`?flash=`).
- **Conséquences** : l'API n'est plus strictement en lecture seule (ADR-029, ADR-030), mais ses deux écritures
  sont circonscrites et contrôlées par la base.
- **Vérifié** :
  - 18 tests SQL ; 9 tests d'API d'actions, lancés après les 65 tests de lecture sur des documents ajoutés pour
    eux, dont le chemin piégé ;
  - contrôles HTTP (401 sans session, 403 sans origine) ;
  - **les boutons cliqués dans Chrome** sur un CV fictif : suppression, redépôt, validation, puis suppression
    depuis la fiche, sans toucher aux autres données.

---

## À trancher
- [x] Fournisseur LLM → Gemini 3.5 Flash-Lite (ADR-017)
- [x] Outil de migration → SQL brut (ADR-010) ; pas d'Alembic pour l'API (ADR-029)
- [x] Bibliothèque de graphiques du dashboard → Recharts (ADR-031)
