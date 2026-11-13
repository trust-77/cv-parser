// Display helpers (French). Pure functions, unit-tested.

const MONTHS = ["janv.", "févr.", "mars", "avr.", "mai", "juin", "juil.", "août", "sept.", "oct.", "nov.", "déc."];

/** Partial date of the contract (ADR-008) → French, never more precise than the CV: "2020-03" → "mars 2020". */
export function formatPartialDate(value: string | null | undefined): string | null {
  if (!value) return null;
  const m = value.match(/^(\d{4})(?:-(\d{2})(?:-(\d{2}))?)?$/);
  if (!m) return value;
  const [, year, month, day] = m;
  if (!month) return year!;
  const monthName = MONTHS[Number(month) - 1] ?? month;
  return day ? `${Number(day)} ${monthName} ${year}` : `${monthName} ${year}`;
}

/** "mars 2020 – aujourd'hui", "2019 – 2021", "depuis 2021"…; falls back on the period as written in the CV. */
export function formatPeriod(start: string | null, end: string | null, isCurrent: boolean,
                             raw?: string | null): string {
  const s = formatPartialDate(start);
  const e = isCurrent ? "aujourd'hui" : formatPartialDate(end);
  if (s && e) return `${s} – ${e}`;
  if (s) return isCurrent ? `depuis ${s}` : s;
  if (e) return `jusqu'à ${e}`;
  return raw ?? "—";
}

const DECIMAL = new Intl.NumberFormat("fr-FR", { maximumFractionDigits: 1 });

/** 4.8 → "4,8 ans", 1 → "1 an", null → "inconnue". */
export function formatYears(years: number | null | undefined): string {
  if (years === null || years === undefined) return "inconnue";
  return `${DECIMAL.format(years)} ${years >= 2 ? "ans" : "an"}`;
}

export function formatPercent(share: number): string {
  return new Intl.NumberFormat("fr-FR", { style: "percent", maximumFractionDigits: 0 }).format(share);
}

export function fullName(first: string | null, last: string | null): string {
  return [first, last].filter(Boolean).join(" ") || "Candidat sans nom";
}

const LANGUAGE_NAMES = new Intl.DisplayNames(["fr"], { type: "language" });

/** "en" → "Anglais" (ISO 639-1 code → French name). */
export function languageName(code: string): string {
  let name: string | undefined;
  try {
    name = LANGUAGE_NAMES.of(code);
  } catch {
    name = undefined;
  }
  return name && name !== code ? name.charAt(0).toUpperCase() + name.slice(1) : code;
}

export const STATUS_LABELS: Record<string, string> = {
  received: "Reçu",
  processing: "En cours",
  done: "Traité",
  needs_review: "À vérifier",
  failed: "En échec",
  purged: "Purgé",
};

/** code → label from a taxonomy list (GET /taxonomies); unknown or null codes are shown as such. */
export function labelOf(items: { code: string; label: string }[], code: string | null | undefined,
                        unknown = "Non renseigné"): string {
  if (!code) return unknown;
  return items.find((i) => i.code === code)?.label ?? code;
}
