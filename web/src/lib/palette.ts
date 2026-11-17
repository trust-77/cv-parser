// Chart colors (ADR-034). Validated with the data-viz palette checker (one hue, monotone lightness,
// visible gaps between steps, lightest step >= 2:1 on white):
//   - ONE color for a nominal series (profiles, skills): the bar length already carries the value;
//   - a single-hue ORDINAL ramp, light → dark, for ordered categories (age, experience, CEFR groups);
//   - grey for "unknown", always labelled: unknown is shown, never hidden.
export const SERIES = "#2a78d6";
export const SERIES_ACTIVE = "#1c5cab";
export const UNKNOWN = "#c3c2b7";
export const ORDINAL_4 = ["#86b6ef", "#3987e5", "#1c5cab", "#0d366b"] as const;
export const ORDINAL_5 = ["#86b6ef", "#5598e7", "#2a78d6", "#1c5cab", "#0d366b"] as const;

export const INK = "#0f1b2d";
export const MUTED = "#6f6d68";
export const GRID = "#e1e0d9";

// The 7 CEFR levels would need 7 colors (adjacent classes blur past ~7): the dashboard groups them into the
// three official CEFR user groups + native. The exact level stays in the tooltip and on the candidate page.
export const LEVEL_GROUPS = [
  { key: "A", label: "A · élémentaire", levels: ["A1", "A2"] },
  { key: "B", label: "B · indépendant", levels: ["B1", "B2"] },
  { key: "C", label: "C · expérimenté", levels: ["C1", "C2"] },
  { key: "native", label: "Natif", levels: ["native"] },
] as const;
export type LevelGroupKey = (typeof LEVEL_GROUPS)[number]["key"] | "unknown";

export function levelGroup(level: string | null): LevelGroupKey {
  return LEVEL_GROUPS.find((g) => (g.levels as readonly string[]).includes(level ?? ""))?.key ?? "unknown";
}

/** [{key: "B2", count: 2}, {key: null, count: 4}, …] → { A: 0, B: 2, C: 0, native: 0, unknown: 4, detail: "B2 : 2 · …" } */
export function groupLevels(levels: { key: string | null; count: number }[]) {
  const out: Record<LevelGroupKey, number> = { A: 0, B: 0, C: 0, native: 0, unknown: 0 };
  for (const l of levels) out[levelGroup(l.key)] += l.count;
  return out;
}
