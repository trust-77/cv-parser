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

---

## À trancher
- [ ] Fournisseur LLM (cloud ou Ollama local) — étape 3
- [x] Outil de migration → SQL brut (ADR-010), Alembic à réévaluer à l'étape 7
- [ ] Bibliothèque de graphiques du dashboard — étape 8
