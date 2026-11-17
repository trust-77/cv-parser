// Client of the FastAPI API. SERVER ONLY: it holds the API key (ADR-031).
// "server-only" makes the build FAIL if a client component ever imports this file, so the key
// cannot end up in the JavaScript sent to the browser.
import "server-only";

import { notFound } from "next/navigation";

import type { components } from "./api-types";
import { type CandidateQuery, toApiParams } from "./query";

type Schemas = components["schemas"];
export type CandidateSummary = Schemas["CandidateSummary"];
export type CandidatePage = Schemas["Page_CandidateSummary_"];
export type CandidateDetail = Schemas["CandidateDetail"];
export type StatsOverview = Schemas["StatsOverview"];
export type Taxonomies = Schemas["Taxonomies"];
export type SkillOption = Schemas["SkillCount"];

export class ApiError extends Error {
  constructor(public readonly status: number, message: string) {
    super(message);
  }
}

function config(): { baseUrl: string; key: string } {
  const key = process.env.CV_API_KEY;
  if (!key) throw new Error("CV_API_KEY is not set");
  return { baseUrl: process.env.CV_API_URL ?? "http://api:8000", key };
}

async function apiGet<T>(path: string, params?: URLSearchParams): Promise<T> {
  const { baseUrl, key } = config();
  const url = new URL(path, baseUrl);
  if (params) url.search = params.toString();
  // no-store: a new CV can arrive at any time, the dashboard always shows the current state
  const res = await fetch(url, { headers: { "X-API-Key": key, Accept: "application/json" }, cache: "no-store" });
  if (res.status === 404) notFound();
  if (!res.ok) throw new ApiError(res.status, `API ${url.pathname} answered HTTP ${res.status}`);
  return (await res.json()) as T;
}

export const getStats = (topSkills = 10) =>
  apiGet<StatsOverview>("/api/v1/stats/overview", new URLSearchParams({ top_skills: String(topSkills) }));

export const getTaxonomies = () => apiGet<Taxonomies>("/api/v1/taxonomies");

/** Skills present in at least one CV, for the filter's autocomplete (filtered in the browser). */
export const getSkills = () => apiGet<SkillOption[]>("/api/v1/skills", new URLSearchParams({ limit: "1000" }));

export const listCandidates = (query: CandidateQuery) =>
  apiGet<CandidatePage>("/api/v1/candidates", toApiParams(query));

export const getCandidate = (id: number) => apiGet<CandidateDetail>(`/api/v1/candidates/${id}`);
