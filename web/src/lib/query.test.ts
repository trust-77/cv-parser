import { describe, expect, it } from "vitest";

import { candidatesHref, parseCandidateQuery, toApiParams } from "./query";

describe("parseCandidateQuery", () => {
  it("gives defaults for an empty URL", () => {
    expect(parseCandidateQuery({})).toEqual({ page: 1, pageSize: 20, profiles: [], skills: [], sort: "received_desc" });
  });

  it("reads every filter", () => {
    const q = parseCandidateQuery({
      q: " Rakoto ", profile: ["data", "devops"], skills: "python, Docker ,", language: "EN", min_level: "B2",
      min_years: "3.5", status: "done", sort: "name", page: "2", page_size: "50",
    });
    expect(q).toEqual({
      page: 2, pageSize: 50, q: "Rakoto", profiles: ["data", "devops"], skills: ["python", "Docker"],
      language: "en", minLevel: "B2", minYears: 3.5, status: "done", sort: "name",
    });
  });

  it("drops invalid values instead of sending them to the API", () => {
    const q = parseCandidateQuery({
      page: "-3", page_size: "1000", profile: "Data Science", language: "english", min_level: "C2",
      min_years: "abc", status: "failed", sort: "random",
    });
    expect(q).toEqual({ page: 1, pageSize: 20, profiles: [], skills: [], sort: "received_desc" });
  });

  it("keeps a minimal level only with a language", () => {
    expect(parseCandidateQuery({ min_level: "B2" }).minLevel).toBeUndefined();
  });

  it("caps the number and length of skills", () => {
    const q = parseCandidateQuery({ skills: Array.from({ length: 15 }, (_, i) => `s${i}`).join(",") });
    expect(q.skills).toHaveLength(10);
  });

  it("accepts 0 years", () => {
    expect(parseCandidateQuery({ min_years: "0" }).minYears).toBe(0);
  });
});

describe("toApiParams", () => {
  it("repeats list parameters, as FastAPI expects", () => {
    const p = toApiParams(parseCandidateQuery({ skills: "python,sql", profile: ["data", "backend"] }));
    expect(p.getAll("skill")).toEqual(["python", "sql"]);
    expect(p.getAll("profile_category")).toEqual(["data", "backend"]);
    expect(p.get("page_size")).toBe("20");
  });
});

describe("candidatesHref", () => {
  it("omits default values", () => {
    expect(candidatesHref(parseCandidateQuery({}))).toBe("/candidates");
  });
  it("keeps the filters when changing page", () => {
    const q = parseCandidateQuery({ skills: "python", language: "en", min_level: "B2" });
    expect(candidatesHref(q, { page: 3 })).toBe("/candidates?skills=python&language=en&min_level=B2&page=3");
  });
  it("round-trips through parseCandidateQuery", () => {
    const q = parseCandidateQuery({ q: "a b", profile: ["data"], skills: "c#,node.js", min_years: "2", sort: "name" });
    const params = Object.fromEntries(new URL(candidatesHref(q), "http://x").searchParams);
    expect(parseCandidateQuery(params)).toEqual(q);
  });
});
