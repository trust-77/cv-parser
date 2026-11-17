// Filters of the candidate list ⇄ URL. Pure functions, unit-tested.
// The URL is the state: a filtered view can be bookmarked, shared or reloaded. Anything invalid in the
// URL is dropped here, so the API never receives a value it would reject (422).

export type SearchParams = Record<string, string | string[] | undefined>;

export const SORTS = ["received_desc", "received_asc", "name", "experience_desc"] as const;
export const LEVELS = ["A1", "A2", "B1", "B2", "C1", "C2", "native"] as const;
export const STATUSES = ["done", "needs_review"] as const;
export const PAGE_SIZES = [10, 20, 50] as const;

export type CandidateQuery = {
  page: number;
  pageSize: (typeof PAGE_SIZES)[number];
  q?: string;
  profiles: string[];
  skills: string[];
  language?: string;
  minLevel?: (typeof LEVELS)[number];
  minYears?: number;
  status?: (typeof STATUSES)[number];
  sort: (typeof SORTS)[number];
};

const DEFAULT_SORT: CandidateQuery["sort"] = "received_desc";
const DEFAULT_PAGE_SIZE: CandidateQuery["pageSize"] = 20;

function first(v: string | string[] | undefined): string | undefined {
  return (Array.isArray(v) ? v[0] : v)?.trim() || undefined;
}

function all(v: string | string[] | undefined): string[] {
  return (Array.isArray(v) ? v : v ? [v] : []).map((s) => s.trim()).filter(Boolean);
}

function oneOf<T extends string>(values: readonly T[], v: string | undefined): T | undefined {
  return values.find((x) => x === v);
}

export function parseCandidateQuery(sp: SearchParams): CandidateQuery {
  const page = Number.parseInt(first(sp.page) ?? "", 10);
  const pageSize = Number.parseInt(first(sp.page_size) ?? "", 10);
  const minYears = Number(first(sp.min_years));
  const language = first(sp.language)?.toLowerCase();
  const q = first(sp.q)?.slice(0, 100);
  const query: CandidateQuery = {
    page: Number.isInteger(page) && page >= 1 && page <= 10_000 ? page : 1,
    pageSize: PAGE_SIZES.find((s) => s === pageSize) ?? DEFAULT_PAGE_SIZE,
    profiles: all(sp.profile).filter((p) => /^[a-z_]{1,40}$/.test(p)),
    // "python, Docker" in one field → ["python", "Docker"] (the API resolves aliases and case)
    skills: all(sp.skills).flatMap((s) => s.split(",")).map((s) => s.trim()).filter(Boolean)
      .map((s) => s.slice(0, 100)).slice(0, 10),
    sort: oneOf(SORTS, first(sp.sort)) ?? DEFAULT_SORT,
  };
  if (q) query.q = q;
  if (language && /^[a-z]{2}$/.test(language)) {
    query.language = language;
    const minLevel = oneOf(LEVELS, first(sp.min_level)); // a minimal level only makes sense with a language
    if (minLevel) query.minLevel = minLevel;
  }
  // 0 = "no minimum" (the slider's start), not "experience known"
  if (first(sp.min_years) !== undefined && Number.isFinite(minYears) && minYears > 0 && minYears <= 80) {
    query.minYears = minYears;
  }
  const status = oneOf(STATUSES, first(sp.status));
  if (status) query.status = status;
  return query;
}

/** Query string for GET /api/v1/candidates (repeated parameters for lists). */
export function toApiParams(query: CandidateQuery): URLSearchParams {
  const p = new URLSearchParams({ page: String(query.page), page_size: String(query.pageSize), sort: query.sort });
  if (query.q) p.set("q", query.q);
  for (const c of query.profiles) p.append("profile_category", c);
  for (const s of query.skills) p.append("skill", s);
  if (query.language) p.set("language", query.language);
  if (query.minLevel) p.set("min_level", query.minLevel);
  if (query.minYears !== undefined) p.set("min_years", String(query.minYears));
  if (query.status) p.append("status", query.status);
  return p;
}

/** URL of the list page for this query (+ overrides), without the default values: short, readable links. */
export function candidatesHref(query: CandidateQuery, overrides: Partial<CandidateQuery> = {}): string {
  const q = { ...query, ...overrides };
  const p = new URLSearchParams();
  if (q.q) p.set("q", q.q);
  for (const c of q.profiles) p.append("profile", c);
  if (q.skills.length) p.set("skills", q.skills.join(","));
  if (q.language) p.set("language", q.language);
  if (q.minLevel) p.set("min_level", q.minLevel);
  if (q.minYears !== undefined) p.set("min_years", String(q.minYears));
  if (q.status) p.set("status", q.status);
  if (q.sort !== DEFAULT_SORT) p.set("sort", q.sort);
  if (q.pageSize !== DEFAULT_PAGE_SIZE) p.set("page_size", String(q.pageSize));
  if (q.page !== 1) p.set("page", String(q.page));
  const s = p.toString();
  return s ? `/candidates?${s}` : "/candidates";
}

export type ActiveFilter = { key: string; label: string; href: string };

/** One removable chip per active filter; each href is the current URL WITHOUT that filter (works without JS). */
export function activeFilters(query: CandidateQuery, names: {
  profile: (code: string) => string; language: (code: string) => string; status: (code: string) => string;
}): ActiveFilter[] {
  const reset = { ...query, page: 1 };
  const chips: ActiveFilter[] = [];
  if (query.q) chips.push({ key: "q", label: `« ${query.q} »`, href: candidatesHref(reset, { q: undefined }) });
  for (const s of query.skills) {
    chips.push({ key: `skill:${s}`, label: s, href: candidatesHref(reset, { skills: query.skills.filter((x) => x !== s) }) });
  }
  for (const p of query.profiles) {
    chips.push({ key: `profile:${p}`, label: names.profile(p), href: candidatesHref(reset, { profiles: query.profiles.filter((x) => x !== p) }) });
  }
  if (query.language) {
    const level = query.minLevel ? ` ≥ ${query.minLevel === "native" ? "natif" : query.minLevel}` : "";
    chips.push({ key: "language", label: `${names.language(query.language)}${level}`,
                 href: candidatesHref(reset, { language: undefined, minLevel: undefined }) });
  }
  if (query.minYears !== undefined) {
    chips.push({ key: "min_years", label: `≥ ${query.minYears} an${query.minYears >= 2 ? "s" : ""} d'expérience`,
                 href: candidatesHref(reset, { minYears: undefined }) });
  }
  if (query.status) chips.push({ key: "status", label: names.status(query.status), href: candidatesHref(reset, { status: undefined }) });
  return chips;
}

/** Sort links of the column headers: a click on the active column flips the direction when it has one. */
export function sortHref(query: CandidateQuery, column: "name" | "experience" | "received"): string {
  const next: CandidateQuery["sort"] =
    column === "name" ? "name"
    : column === "experience" ? "experience_desc"
    : query.sort === "received_desc" ? "received_asc" : "received_desc";
  return candidatesHref(query, { sort: next, page: 1 });
}
