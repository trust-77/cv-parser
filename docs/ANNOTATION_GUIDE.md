# Guide d'annotation — vérité terrain des CV de test

Un JSON attendu (`tests/fixtures/expected/<cv>.json`) décrit la sortie **parfaite** du LLM pour le PDF du même nom,
selon le contrat `n8n/schemas/cv_extraction.schema.json`. Ce guide fixe les cas ambigus, pour que « correct »
ait le même sens pour l'annotateur, le prompt et le script d'évaluation (`scripts/evaluate.py`).

## 1. Principe

On annote **ce qui est écrit**, avec les règles du prompt : null si absent, jamais de déduction. Si le CV
est ambigu au point que deux annotateurs pourraient diverger, on le **corrige** (le CV est fictif) plutôt que
d'accepter une vérité terrain discutable.

## 2. Règles par champ

| Champ | Règle |
|---|---|
| `first_name` / `last_name` | tels qu'écrits ; un nom écrit en MAJUSCULES reste en majuscules |
| `headline` | le titre sous le nom, sans les décorations (pas de « — » ni de ville) |
| `location` | ville et pays **écrits** ; `country_code` seulement si le pays est écrit |
| URL | telles qu'imprimées, sans ajouter `https://` |
| `summary`, `description` | texte exact, **sur une seule ligne** (les retours à la ligne du PDF ne comptent pas) |
| `degree` / `field_of_study` | **type de diplôme** / **spécialité** : « BTS SIO » → `BTS` + `SIO` ; « Master Génie logiciel » → `Master` + `Génie logiciel` ; « Licence professionnelle Développement web » → `Licence professionnelle` + `Développement web` |
| `company` | l'employeur ou le client **nommé** ; null pour un freelance sans client nommé (jamais « Freelance ») |
| `period_raw` | la période exacte du CV, avec ses tirets et ses mots |
| dates | précision écrite : « 2019 » → `2019`, « mars 2020 » ou « 03/2020 » → `2020-03` ; « depuis 2021 » → début `2021`, `is_current` = true |
| `employment_type` | selon `docs/TAXONOMIES.md` ; null si aucune mention de contrat |
| `technologies` | seulement celles citées **dans** l'expérience ou le projet |
| `skills` | toutes les mentions de la section compétences, telles qu'écrites, **doublons compris** |
| `languages.level` | grille du prompt (courant → C1…) ; score (TOEIC) ou « lu, écrit » → null |
| `profile_category` | profil dominant (titre + expériences récentes) ; null si le CV ne permet pas de trancher |
| `warnings` | **non évalué** (le LLM peut légitimement signaler un doute) |

## 3. Comment l'évaluation compare

- **Champs simples** : égalité après normalisation des espaces (retours à la ligne compris), de la casse, des
  tirets (– — -) et des apostrophes (’ '). Les URL sont comparées sans espaces ni `https://`, `www.` ou `/` final ;
  les téléphones sur leurs seuls chiffres et `+`.
- **Un null attendu compte** : renvoyer une valeur là où le CV n'en a pas est une hallucination, donc une erreur.
  Le rapport donne aussi le score sur les seuls champs renseignés.
- **Listes d'objets** (formations, expériences, langues, certifications, projets) : appariement **par contenu**
  (et non par position), puis comparaison champ par champ. Un élément manquant compte tous ses champs faux ;
  un élément en trop est compté à part.
- **Compétences, technologies, centres d'intérêt** : comparaison d'ensembles → précision, rappel, F1.
- **Textes libres** (`summary`, `description`) : similarité ≥ 0,9 ; rapportés à part, hors objectif.
- **On évalue la sortie brute du LLM**, pas la base : la normalisation SQL (une ligne, URL, catalogue) ne change
  pas la note. Le rapport contrôle à part qu'aucune valeur stockée ne contient de retour à la ligne.
- **Une passe est bruitée** (ADR-028) : une erreur isolée hors du périmètre d'un changement se rejoue avant
  d'être attribuée au prompt.
