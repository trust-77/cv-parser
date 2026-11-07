# Prompts d'extraction

Un fichier par version (`extract_cv.vN.md`). **Un fichier déjà utilisé ne se modifie plus** : chaque run
enregistre `prompt_version` dans `extraction_runs`, et ce nom doit toujours désigner le même texte.
Le prompt actif est choisi dans le nœud *Config* du workflow `cv_ingest` (`prompt_file`).

Contraintes techniques :
- **aucune accolade** dans un prompt : le message système passe par un template LangChain, où `{…}` est une
  variable ;
- le format de sortie n'est pas décrit ici : n8n ajoute le JSON Schema (`cv_extraction.llm.json`) aux
  instructions.

| Version | Changement | Mesure (CV de test) |
|---|---|---|
| v1 | version initiale | cv_01 : 84/88 champs — le pays n'est pas extrait |
| v2 | exemple de localisation neutre : l'exemple « Antananarivo » de v1 poussait le modèle à mettre `country = null` pour cette ville | cv_01 : 86/88 · cv_02 : 85/92 · cv_03 : 90/90 (écarts restants : retours à la ligne recopiés, « BTS SIO ») |
