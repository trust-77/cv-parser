# Workflow n8n — conception détaillée

Cible des étapes 4 (MVP) et 5 (robustesse). Principe (ADR-014) : **n8n orchestre, PostgreSQL décide.**
Toute écriture passe par 4 fonctions SQL (`db/migrations/003_ingest.sql`), appelées avec le rôle `cv_ingest`,
qui n'a aucun accès direct aux tables.

| Fonction | Quand | Résultat |
|---|---|---|
| `register_document(file_name, sha256, size, execution_id)` | fichier détecté | `new` · `retry` · `duplicate` · `purged` |
| `start_extraction(document_id, raw_text, provider, model, prompt_version, schema_version, execution_id)` | texte extrait | `started` (+ `run_id`) · `no_text_layer` |
| `ingest_cv(run_id, payload, metrics)` | sortie LLM reçue | `done` · `needs_review` (+ raisons) · exception `CV001` |
| `mark_failed(execution_id, reason, raw_output, metrics)` | toute erreur | document + run en cours → `failed` |

> **État (étape 5)** : la vue d'ensemble ci-dessous est implémentée par `cv_ingest` (25 nœuds) et
> `cv_ingest_error`, avec les écarts suivants :
> - le PDF est relu **après** `register_document` (« Read CV again »), pour qu'un PDF illisible soit enregistré
>   en base (`unreadable_pdf`) ;
> - les doublons et les documents purgés sont supprimés ;
> - les fichiers rangés sont nommés `<document_id>_<nom>` ;
> - un seul nœud Code « File operation » fait tous les déplacements et suppressions, piloté par trois nœuds
>   *Route* (`processed` / `failed` / `delete`).
>
> Vérification : `scripts/e2e_check.sh` (ADR-023).

## 1. Vue d'ensemble (cible)

```mermaid
flowchart TD
    T["① Local File Trigger<br/>/data/cvs/inbox · *.pdf<br/>polling + await write finish"] --> R["② Read File from Disk"]
    R --> H["③ SHA-256 + taille<br/>(méthode : voir §6)"]
    H --> REG[["register_document()"]]
    REG -- "duplicate" --> DEL1["Supprimer le fichier<br/>(l'original est déjà conservé)"] --> STOP1([fin])
    REG -- "purged" --> DEL2["Supprimer le fichier<br/>(personne effacée, ne jamais retraiter)"] --> STOP2([fin])
    REG -- "new / retry" --> X["⑤ Extract from File (PDF)<br/>→ texte brut"]
    X --> SE[["start_extraction()<br/>stocke le texte, contrôle sa longueur"]]
    SE -- "no_text_layer<br/>(document déjà failed)" --> MVF
    SE -- "started → run_id" --> LLM["⑦ LLM structuré<br/>schéma cv_extraction.llm.json · T° 0–0.2"]
    LLM --> V{"JSON conforme ?"}
    V -- "non" --> FIX["Auto-fixing parser<br/>(1 nouvel essai)"]
    FIX --> V2{"conforme ?"}
    V2 -- "non" --> MF1[["mark_failed(execution, 'invalid_llm_output', sortie brute)"]] --> MVF
    V2 -- "oui" --> ING
    V -- "oui" --> ING[["ingest_cv(run_id, payload, metrics)<br/>normalisation + contrôles qualité + insertion<br/>en UNE transaction"]]
    ING -- "exception CV001 / SQL" --> MF2[["mark_failed(execution, message, payload)"]] --> MVF
    ING -- "done / needs_review" --> MVP["Déplacer vers processed/"]
    MVF["Déplacer vers failed/"]

    ERR["⑪ Error Trigger<br/>(workflow d'erreur séparé)"] -.-> MF3[["mark_failed(execution, message)"]] -.-> MVF
```

Chaque appel du nœud Postgres est **sa propre transaction**. C'est indispensable : quand `ingest_cv` échoue,
tout ce qu'il a écrit est annulé, y compris la sortie brute. `mark_failed`, appelé ensuite dans une **nouvelle**
transaction, réenregistre cette sortie pour l'audit.

## 2. Cycle de vie des statuts

```mermaid
stateDiagram-v2
    [*] --> processing : register_document → new
    processing --> failed : no_text_layer / mark_failed
    processing --> done : ingest_cv sans raison
    processing --> needs_review : ingest_cv avec raisons
    failed --> processing : redépôt du fichier → retry
    done --> processing : retraitement explicite (admin)
    needs_review --> processing : retraitement explicite (admin)
    done --> purged : purge_candidate
    needs_review --> purged : purge_candidate
    failed --> purged : purge_candidate
    purged --> [*]
```

`received` reste réservé à un futur mode « dépôt puis traitement différé ». En v1, `register_document` crée
directement le document en `processing`.

## 3. Règles de décision

| Cas | Statut document | Fichier | Données en base |
|---|---|---|---|
| Hash connu, document `done` / `needs_review` / `processing` | *(inchangé)* | supprimé | rien de nouveau |
| Hash d'un document purgé | `purged` *(inchangé)* | **supprimé** | rien (jamais retraité) |
| Hash d'un document `failed` | `processing` (nouvelle tentative) | traité | nouveau run |
| Texte < 200 caractères | `failed` · `no_text_layer: …` | `failed/` | `raw_text` conservé, pas de run |
| Erreur API LLM (après les essais n8n) | `failed` · message | `failed/` | run `failed` |
| JSON non conforme après auto-fix | `failed` · `invalid_llm_output` | `failed/` | run `failed` + sortie brute |
| Erreur de structure (`CV001`) ou SQL | `failed` · message | `failed/` | transaction annulée, run `failed` + sortie brute |
| Inséré, avec au moins une raison | `needs_review` · raisons | `processed/` | tout |
| Inséré, aucune raison | `done` | `processed/` | tout |

**Raisons qui produisent `needs_review`** (calculées dans `ingest_cv`, une ligne par raison dans `status_reason`) :
- valeur invalide sur un champ optionnel, mise à `NULL` : email, date (`2020-02-30`), code pays/langue,
  valeur hors taxonomie ;
- incohérence corrigée : fin avant début, expérience « en cours » avec une date de fin ;
- élément inexploitable écarté : expérience sans poste ni entreprise, formation sans diplôme ni établissement,
  langue en double ;
- contrôles qualité : ni prénom ni nom ; ni email ni téléphone ; aucune expérience **et** aucune formation ;
- chaque `warning` signalé par le LLM (`llm: …`).

> **`failed` vs `needs_review`** : `failed` = le pipeline n'a pas pu produire de candidat.
> `needs_review` = un candidat existe, mais un humain devrait jeter un œil.

## 4. Appels SQL depuis n8n

Nœud Postgres, opération *Execute Query*, **toujours avec des paramètres** (`$1`, `$2`…), jamais en concaténant
du texte. Le nom de fichier et la sortie LLM viennent de l'extérieur : concaténer, c'est ouvrir la porte à
l'injection SQL.

```sql
SELECT * FROM register_document($1, $2, $3, $4);                 -- name, sha256, size, {{$execution.id}}
SELECT * FROM start_extraction($1, $2, $3, $4, $5, $6, $7);      -- doc id, text, provider, model, prompt, schema, exec
SELECT * FROM ingest_cv($1, $2::jsonb, $3::jsonb);               -- run id, payload, {"input_tokens":…}
SELECT mark_failed($1, $2, $3::jsonb);                           -- {{$execution.id}}, message, raw output
```

Un fichier = une exécution (le Local File Trigger déclenche une exécution par fichier). L'id d'exécution suffit
donc à retrouver le document : il est enregistré dans `cv_documents.last_execution_id` dès `register_document`.
Le workflow d'erreur, qui ne connaît que l'exécution en échec, peut ainsi appeler `mark_failed`.

## 5. Points connus pour les étapes 4 et 5

- **Schéma pour le LLM** : utiliser `n8n/schemas/cv_extraction.llm.json` (généré, sans `$ref`), jamais la
  source. `scripts/check_contract.sh` échoue si les deux divergent.
- **Documents bloqués en `processing`** (crash de n8n en cours de traitement) : `register_document` les voit
  comme `duplicate` et `mark_failed` ne peut plus les retrouver si l'exécution a disparu. Il faudra une règle de
  reprise (par ex. `processing` depuis plus d'une heure → `failed`) à l'étape 5.
- **Seuil de 200 caractères** : paramètre `p_min_text_length` de `start_extraction`, à calibrer sur le jeu de
  test (étape 6).
- **Échec du déplacement de fichier après `ingest_cv`** : les données sont correctes et le document reste
  `done`. `mark_failed` renvoie `NULL` et ne touche à rien. Le fichier reste dans `inbox/` : c'est à
  journaliser.

## 6. Options étudiées à l'étape 3 (tranché : ADR-018)

> **Décision** : option **B** pour les deux questions (nœud Code + `crypto`/`fs`), validée par un test réel
> sur la stack (trigger en polling → lecture → hash → déplacement → Postgres en `cv_n8n`).
> Réglages du Local File Trigger validés : dossier `/data/cvs/inbox`, événement `add`, `usePolling`,
> `awaitWriteFinish`, `depth` = 0, `ignored` = `**/.gitkeep`. Délai observé entre dépôt et déplacement : ~6 s.
> Les tableaux ci-dessous restent comme trace de la comparaison.

### 6.1 Déplacer ou supprimer un fichier

n8n n'a pas de nœud natif « déplacer » ou « supprimer un fichier ». *Read/Write Files from Disk* lit et écrit,
mais ne supprime pas.

| Option | Pour | Contre |
|---|---|---|
| **A. Execute Command réactivé** (retiré de `NODES_EXCLUDE`) : `mv` / `rm` | Le plus simple, visible dans le workflow, aucun code | Exclu par défaut depuis n8n 2.0 pour une raison : **shell arbitraire** dans le conteneur pour quiconque peut éditer un workflow ; nom de fichier à échapper (injection de commande) ; ignore `N8N_RESTRICT_FILE_ACCESS_TO` |
| **B. Code + `NODE_FUNCTION_ALLOW_BUILTIN=fs,crypto`** : `fs.renameSync` / `fs.unlinkSync` | Pas de shell, pas d'injection de commande, gère aussi le hash (`crypto`) | Donne `fs` à **tous** les nœuds Code (lecture/écriture de tout fichier accessible au processus, contourne aussi `N8N_RESTRICT_FILE_ACCESS_TO`) ; avec les *task runners* (mode par défaut en 2.x), le code s'exécute dans le runner : l'autorisation des modules et l'accès au volume se configurent **côté runner**, à vérifier |
| **C. Write File (copie) sans suppression** | 100 % natif, respecte `N8N_RESTRICT_FILE_ACCESS_TO` | Ce n'est pas un déplacement : les PDF restent dans `inbox/`, en double (données personnelles) ; un redémarrage peut relister le dossier (sans danger, grâce à `register_document`, mais bruyant) ; la purge doit nettoyer deux endroits |
| **D. Petit service dédié** (conteneur « file-mover » avec une API HTTP minimale, appelé par *HTTP Request*) | n8n n'a ni shell ni `fs` ; le service ne sait faire que `move(inbox → processed\|failed)` et `delete` dans les dossiers prévus | Un service de plus à écrire, sécuriser et maintenir |
| **E. Ne pas déplacer depuis n8n** : la base fait foi, un job périodique (cron hôte) range les fichiers selon `cv_documents.status` | n8n ne touche jamais au disque en écriture | Délai entre traitement et rangement ; le job a besoin d'un accès en lecture à la base (rôle dédié) |

Critères pour décider : surface d'attaque, simplicité, compatibilité avec les *task runners* de n8n 2.x, respect
de `N8N_RESTRICT_FILE_ACCESS_TO`, testabilité.

### 6.2 Calculer le SHA-256

| Option | Pour | Contre |
|---|---|---|
| **A. Nœud Crypto** (action *Hash*, SHA256, sur la donnée binaire) | Natif, aucune configuration | Vérifier qu'il hache bien le **contenu** du fichier (et pas une référence) avec le stockage binaire *filesystem* de n8n 2.x, et que la sortie est en hexadécimal minuscule |
| **B. Code + `crypto`** (`NODE_FUNCTION_ALLOW_BUILTIN=crypto`) | Contrôle total (lecture du buffer via `this.helpers.getBinaryDataBuffer`, format hex) | Ouvre la liste des modules autorisés (portée limitée si seul `crypto` est autorisé) ; même question *task runner* que 6.1 B |
| **C. En SQL** (`encode(sha256($1::bytea), 'hex')`) | Une seule source de vérité, testable en SQL | Le PDF entier transite vers PostgreSQL (en base64) uniquement pour être haché |

Vérification commune, quelle que soit l'option : comparer avec `sha256sum` sur l'hôte pour les 3 CV de
`tests/fixtures/cvs/`. `register_document` met de toute façon le hash en minuscules.
