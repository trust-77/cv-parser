# Workflow n8n — conception détaillée

Ce document est la **cible** des étapes 4 (MVP) et 5 (robustesse). Il sera ajusté à l'implémentation.

## 1. Vue d'ensemble

```mermaid
flowchart TD
    T["① Local File Trigger<br/>/data/cvs/inbox · *.pdf<br/>polling + await write finish"] --> R["② Read File from Disk<br/>(binaire)"]
    R --> H["③ Code : SHA-256 + taille"]
    H --> Q{"SELECT id FROM cv_documents<br/>WHERE file_sha256 = …"}
    Q -- "existe déjà" --> DUP["Déplacer vers failed/<br/>préfixe duplicate__<br/>(aucune ligne créée)"] --> STOP1([fin])
    Q -- "nouveau" --> INS["④ INSERT cv_documents<br/>status = processing"]
    INS --> X["⑤ Extract from File (PDF)<br/>→ raw_text"]
    X --> QT{"⑥ texte ≥ 200 caractères ?"}
    QT -- "non (PDF scanné ?)" --> F1["status = failed<br/>reason = no_text_layer"] --> MVF
    QT -- "oui" --> RUN["UPDATE raw_text<br/>INSERT extraction_runs (running)"]
    RUN --> LLM["⑦ LLM structuré<br/>schéma cv_extraction · T° 0–0.2"]
    LLM --> V{"⑧ JSON valide<br/>vs schéma ?"}
    V -- "non" --> FIX["Auto-fixing parser<br/>(1 nouvel essai)"]
    FIX --> V2{"valide ?"}
    V2 -- "non" --> F2["run = failed<br/>doc = failed, reason = invalid_llm_output<br/>(sortie brute conservée)"] --> MVF
    V2 -- "oui" --> N
    V -- "oui" --> N["⑧ Code : normalisation<br/>dates → date + précision<br/>compétences → alias<br/>niveaux, dédoublonnage"]
    N --> DB["⑨ Transaction SQL<br/>candidates + tables filles<br/>run = succeeded"]
    DB --> QC{"Contrôles qualité"}
    QC -- "OK" --> D1["⑩ status = done"] --> MVP["Déplacer vers processed/"]
    QC -- "alerte" --> D2["status = needs_review<br/>reason = …"] --> MVP
    MVF["Déplacer vers failed/"]

    ERR["⑪ Error Trigger<br/>(workflow d'erreur séparé)"] -.-> F3["run = failed + error_message<br/>doc = failed + status_reason"] -.-> MVF
```

## 2. Cycle de vie des statuts

```mermaid
stateDiagram-v2
    [*] --> processing : nouveau fichier (hash inconnu)
    processing --> failed : texte absent / LLM en erreur / JSON invalide après réparation / exception
    processing --> done : inséré + contrôles OK
    processing --> needs_review : inséré + alerte qualité
    failed --> processing : retraitement explicite
    needs_review --> processing : retraitement explicite
    done --> processing : retraitement explicite (nouveau prompt)
```

`received` est réservé à un futur mode « dépôt puis traitement différé ». En v1, le workflow crée
directement la ligne en `processing`.

## 3. Règles de décision

| Cas | Statut document | Fichier | Données en base |
|---|---|---|---|
| Hash déjà connu | *(inchangé)* | `failed/duplicate__<nom>` | rien de nouveau |
| Texte < 200 caractères | `failed` · `no_text_layer` | `failed/` | `cv_documents` (+ `raw_text`) |
| Erreur API LLM (après les essais n8n) | `failed` · message | `failed/` | `cv_documents` + `extraction_runs` (`failed`) |
| JSON invalide après auto-fix | `failed` · `invalid_llm_output` | `failed/` | + `raw_llm_output` conservé |
| Contrainte SQL violée à l'insertion | `failed` · message SQL | `failed/` | transaction annulée, run `failed` |
| Inséré mais alerte qualité | `needs_review` · raison | `processed/` | tout |
| Inséré, RAS | `done` | `processed/` | tout |

**Contrôles qualité → `needs_review`** (première version, à affiner à l'étape 6) :
- ni prénom ni nom ;
- ni email ni téléphone ;
- aucune expérience **et** aucune formation ;
- éléments écartés à la normalisation (date illisible, email invalide mis à `null`…).

> **`failed` vs `needs_review`** : `failed` = le pipeline n'a pas pu produire de candidat.
> `needs_review` = un candidat existe, mais un humain devrait jeter un œil.

## 4. Points d'implémentation à trancher plus tard

- **Transaction d'insertion (étape 4)** : soit le nœud Postgres en mode *transaction* (plusieurs requêtes),
  soit une fonction SQL `ingest_extraction(run_id, payload jsonb)` qui insère tout atomiquement
  (un seul appel depuis n8n, testable en SQL pur). La 2ᵉ option est plus robuste. À décider à l'étape 4.
- **`$ref` / `$defs` dans le Structured Output Parser** : à vérifier sur n8n 2.x. Si les références ne
  sont pas résolues, on génère une version « dépliée » du schéma par script (la source reste le fichier versionné).
- **Workflow d'erreur (étape 5)** : l'Error Trigger ne reçoit pas les données de l'item. Il faut retrouver
  le document (par `n8n_execution_id` stocké dans `extraction_runs`, ou par nom de fichier).
- **Seuil de 200 caractères** : à calibrer sur le jeu de test (étape 6).
