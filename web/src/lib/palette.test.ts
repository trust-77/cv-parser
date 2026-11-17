import { describe, expect, it } from "vitest";

import { groupLevels, levelGroup } from "./palette";

describe("CEFR level groups", () => {
  it.each([["A1", "A"], ["A2", "A"], ["B2", "B"], ["C1", "C"], ["native", "native"], [null, "unknown"], ["Z9", "unknown"]])(
    "%s → %s", (level, group) => expect(levelGroup(level)).toBe(group));

  it("sums the counts per group, keeping the unknown", () => {
    expect(groupLevels([{ key: "A1", count: 1 }, { key: "B1", count: 1 }, { key: "B2", count: 2 }, { key: "C1", count: 3 },
                        { key: null, count: 4 }]))
      .toEqual({ A: 1, B: 3, C: 3, native: 0, unknown: 4 });
  });
});
