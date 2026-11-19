// French wording of the review reasons (ADR-036). The database keeps stable English CODES (an audit log you
// can grep: "quality: no email nor phone", "experiences[1].start_date: invalid date …"); the dashboard
// translates them. Pure functions, unit-tested; an unknown reason is shown as is rather than hidden.

const SECTIONS: Record<string, [string, string]> = {   // [singular label, feminine?] for "n°"
  educations: ["Formation", "f"],
  experiences: ["Expérience", "f"],
  skills: ["Compétence", "f"],
  languages: ["Langue", "f"],
  certifications: ["Certification", "f"],
  projects: ["Projet", "m"],
};

const FIELDS: Record<string, string> = {
  first_name: "prénom", last_name: "nom", headline: "titre", email: "e-mail", phone: "téléphone",
  birth_date: "date de naissance", summary: "résumé", profile_category: "catégorie de profil",
  linkedin_url: "LinkedIn", github_url: "GitHub", website_url: "site web",
  "location.city": "ville", "location.country": "pays", "location.country_code": "code pays",
  degree: "diplôme", field_of_study: "spécialité", institution: "établissement",
  job_title: "poste", company: "entreprise", employment_type: "type de contrat", employment_type_raw: "type de contrat écrit",
  start_date: "date de début", end_date: "date de fin", period_raw: "période", description: "description",
  name: "nom", category: "catégorie", language_code: "code de langue", level: "niveau", level_raw: "niveau écrit",
  issuer: "organisme", issued_date: "date d'obtention", url: "lien", technologies: "technologies",
};

const REF_TABLES: Record<string, string> = {
  ref_profile_category: "catégories de profil",
  ref_employment_type: "types de contrat",
  ref_skill_category: "catégories de compétence",
  ref_language_level: "niveaux de langue",
};

/** "experiences[1].start_date" → "Expérience n° 2 › date de début"; "candidate.email" → "E-mail". */
export function fieldLabel(path: string): string {
  const item = path.match(/^(\w+)\[(\d+)\](?:\.(.+))?$/);
  let label: string;
  if (item) {
    const [, section, index, field] = item;
    const name = SECTIONS[section!]?.[0] ?? section!;
    label = `${name} n° ${Number(index) + 1}${field ? ` › ${FIELDS[field] ?? field}` : ""}`;
  } else {
    const field = path.replace(/^candidate\./, "");
    label = FIELDS[field] ?? field;
  }
  return label.charAt(0).toUpperCase() + label.slice(1);
}

const QUALITY: Record<string, string> = {
  "no first name nor last name": "Ni prénom ni nom trouvés dans le CV",
  "no email nor phone": "Ni e-mail ni téléphone trouvés dans le CV",
  "no experience nor education": "Aucune expérience ni formation trouvée dans le CV",
};

const ITEM_PROBLEMS: Record<string, string> = {
  "neither degree nor institution, ignored": "ni diplôme ni établissement, élément ignoré",
  "neither job_title nor company, ignored": "ni poste ni entreprise, élément ignoré",
  "neither name nor description, ignored": "ni nom ni description, élément ignoré",
  "end_date before start_date, end_date ignored": "date de fin antérieure à la date de début, date de fin ignorée",
  "ongoing experience with an end_date, end_date ignored": "expérience en cours avec une date de fin, date de fin ignorée",
};

// PostgreSQL format('%L') quotes a value as 'it''s': unquote it
const unquote = (v: string) => v.replace(/^'(.*)'$/s, "$1").replace(/''/g, "'");

export function translateReason(reason: string): string {
  const r = reason.trim();
  let m: RegExpMatchArray | null;
  // why a document FAILED (status_reason written by start_extraction and the n8n workflows)
  if ((m = r.match(/^no_text_layer: (\d+) characters extracted \(minimum (\d+)\)$/))) {
    return `PDF sans texte exploitable, probablement scanné : ${m[1]} caractère${Number(m[1]) > 1 ? "s" : ""} extrait${Number(m[1]) > 1 ? "s" : ""} (${m[2]} au minimum). La lecture des PDF scannés (OCR) n'est pas prise en charge.`;
  }
  if ((m = r.match(/^unreadable_pdf: (.*)$/s))) return `PDF illisible ou endommagé (${m[1]})`;
  if ((m = r.match(/^llm_error: (.*)$/s))) return `Le service d'IA n'a pas pu traiter le CV : ${m[1]}`;
  if ((m = r.match(/^ingest_error: (.*)$/s))) return `Les données extraites n'ont pas pu être enregistrées : ${m[1]}`;
  if ((m = r.match(/^workflow_error at ([^:]+): (.*)$/s))) return `Erreur imprévue du traitement (étape « ${m[1]} ») : ${m[2]}`;
  if ((m = r.match(/^quality: (.+)$/))) return QUALITY[m[1]!] ?? r;
  if ((m = r.match(/^llm: (.+)$/s))) return `Remarque de l'IA : ${m[1]}`;
  if ((m = r.match(/^([\w.[\]]+): invalid date ('.*'), ignored$/s))) {
    return `${fieldLabel(m[1]!)} : date illisible « ${unquote(m[2]!)} », ignorée`;
  }
  if ((m = r.match(/^([\w.[\]]+): invalid value ('.*'), ignored$/s))) {
    return `${fieldLabel(m[1]!)} : valeur invalide « ${unquote(m[2]!)} », ignorée`;
  }
  if ((m = r.match(/^([\w.[\]]+): ('.*') not in (\w+), ignored$/s))) {
    return `${fieldLabel(m[1]!)} : « ${unquote(m[2]!)} » ne fait pas partie des ${REF_TABLES[m[3]!] ?? m[3]}, valeur ignorée`;
  }
  if ((m = r.match(/^([\w[\]]+): language ('.*') listed twice, ignored$/))) {
    return `${fieldLabel(m[1]!)} : langue « ${unquote(m[2]!)} » déjà listée, doublon ignoré`;
  }
  if ((m = r.match(/^([\w[\]]+): (.+)$/)) && ITEM_PROBLEMS[m[2]!]) {
    return `${fieldLabel(m[1]!)} : ${ITEM_PROBLEMS[m[2]!]}`;
  }
  return r; // unknown format: shown as is (never hidden)
}
