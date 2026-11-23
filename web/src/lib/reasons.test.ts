import { describe, expect, it } from "vitest";

import { fieldLabel, translateReason } from "./reasons";

describe("fieldLabel", () => {
  it.each([
    ["candidate.email", "E-mail"],
    ["candidate.location.country_code", "Code pays"],
    ["experiences[1].start_date", "Expérience n° 2 › date de début"],
    ["educations[0]", "Formation n° 1"],
    ["skills[3].category", "Compétence n° 4 › catégorie"],
    ["certifications[0].issued_date", "Certification n° 1 › date d'obtention"],
  ])("%s → %s", (path, label) => expect(fieldLabel(path)).toBe(label));
});

// every format produced by db/migrations/003_ingest.sql (ingest_cv and its helpers)
describe("translateReason", () => {
  it.each([
    ["quality: no first name nor last name", "Ni prénom ni nom trouvés dans le CV"],
    ["quality: no email nor phone", "Ni e-mail ni téléphone trouvés dans le CV"],
    ["quality: no experience nor education", "Aucune expérience ni formation trouvée dans le CV"],
    ["llm: La date de fin est ambiguë.", "Remarque de l'IA : La date de fin est ambiguë."],
    ["experiences[1].start_date: invalid date '2020-13', ignored",
     "Expérience n° 2 › date de début : date illisible « 2020-13 », ignorée"],
    ["candidate.email: invalid value 'jean.dupont', ignored", "E-mail : valeur invalide « jean.dupont », ignorée"],
    ["candidate.profile_category: 'blockchain' not in ref_profile_category, ignored",
     "Catégorie de profil : « blockchain » ne fait pas partie des catégories de profil, valeur ignorée"],
    ["languages[2].level: 'D1' not in ref_language_level, ignored",
     "Langue n° 3 › niveau : « D1 » ne fait pas partie des niveaux de langue, valeur ignorée"],
    ["languages[1]: language 'en' listed twice, ignored", "Langue n° 2 : langue « en » déjà listée, doublon ignoré"],
    ["educations[0]: neither degree nor institution, ignored", "Formation n° 1 : ni diplôme ni établissement, élément ignoré"],
    ["experiences[0]: neither job_title nor company, ignored", "Expérience n° 1 : ni poste ni entreprise, élément ignoré"],
    ["projects[0]: neither name nor description, ignored", "Projet n° 1 : ni nom ni description, élément ignoré"],
    ["experiences[2]: end_date before start_date, end_date ignored",
     "Expérience n° 3 : date de fin antérieure à la date de début, date de fin ignorée"],
    ["experiences[0]: ongoing experience with an end_date, end_date ignored",
     "Expérience n° 1 : expérience en cours avec une date de fin, date de fin ignorée"],
  ])("%s", (code, french) => expect(translateReason(code)).toBe(french));

  it.each([
    ["no_text_layer: 0 characters extracted (minimum 200)",
     "PDF sans texte exploitable, probablement scanné : 0 caractère extrait (200 au minimum). La lecture des PDF scannés (OCR) n'est pas prise en charge."],
    ["unreadable_pdf: Invalid PDF structure.", "PDF illisible ou endommagé (Invalid PDF structure.)"],
    ["llm_error: quota exceeded", "Le service d'IA n'a pas pu traiter le CV : quota exceeded"],
    ["ingest_error: invalid payload: skills must be an array",
     "Les données extraites n'ont pas pu être enregistrées : invalid payload: skills must be an array"],
    ["workflow_error at Load prompt: file not found", "Erreur imprévue du traitement (étape « Load prompt ») : file not found"],
  ])("failure %s", (code, french) => expect(translateReason(code)).toBe(french));

  it("unquotes PostgreSQL literals ('it''s')", () =>
    expect(translateReason("candidate.email: invalid value 'l''adresse', ignored")).toBe("E-mail : valeur invalide « l'adresse », ignorée"));
  it("keeps an unknown reason as is (never hidden)", () => expect(translateReason("something new")).toBe("something new"));
});
