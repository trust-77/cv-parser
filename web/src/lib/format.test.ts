import { describe, expect, it } from "vitest";

import { formatPartialDate, formatPeriod, formatYears, fullName, labelOf, languageName } from "./format";

describe("formatPartialDate (never more precise than the CV)", () => {
  it.each([
    ["2019", "2019"],
    ["2020-03", "mars 2020"],
    ["1998-04-12", "12 avr. 1998"],
    [null, null],
  ])("%s → %s", (input, out) => expect(formatPartialDate(input)).toBe(out));
});

describe("formatPeriod", () => {
  it("joins start and end", () => expect(formatPeriod("2019", "2021-06", false)).toBe("2019 – juin 2021"));
  it("ongoing", () => expect(formatPeriod("2022-01", null, true)).toBe("janv. 2022 – aujourd'hui"));
  it("start only", () => expect(formatPeriod("2022", null, false)).toBe("2022"));
  it("no date → period as written", () => expect(formatPeriod(null, null, false, "Été 2020")).toBe("Été 2020"));
});

describe("formatYears", () => {
  it.each([
    [4.8, "4,8 ans"],
    [1, "1 an"],
    [0, "0 an"],
    [null, "inconnue"],
  ])("%s → %s", (input, out) => expect(formatYears(input)).toBe(out));
});

describe("misc", () => {
  it("fullName", () => {
    expect(fullName("Hery", "RAKOTO")).toBe("Hery RAKOTO");
    expect(fullName(null, null)).toBe("Candidat sans nom");
  });
  it("languageName", () => {
    expect(languageName("en")).toBe("Anglais");
    expect(languageName("mg")).toBe("Malgache");
  });
  it("labelOf", () => {
    const items = [{ code: "data", label: "Data" }];
    expect(labelOf(items, "data")).toBe("Data");
    expect(labelOf(items, null)).toBe("Non renseigné");
    expect(labelOf(items, "unknown")).toBe("unknown");
  });
});
