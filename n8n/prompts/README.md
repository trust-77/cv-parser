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
| v3 | section *Educations* : `degree` = type de diplôme seul, la spécialité va dans `field_of_study` (exemples **absents** du jeu de test, pour ne pas lui apprendre les réponses) ; `company` null si aucun employeur n'est nommé (freelance) | 10 CV, 1re passe : diplômes 3 erreurs → 0, freelance 1 → 0 ; 4 erreurs **non reproduites** au second passage (ADR-028). Rubriques principales 98,5 à 100 % |
| v3 (2e passage) | — | 10 CV : mêmes scores ; les erreurs de pays et de code langue de cv_10 **se reproduisent** (2 passages sur 3) → faiblesse réelle, candidate pour un v4 |
