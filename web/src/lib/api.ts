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

export type DocumentItem = Schemas["DocumentItem"];
export type DocumentPage = Schemas["Page_DocumentItem_"];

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

export const listDocuments = (status: "needs_review" | "failed", pageSize = 100) =>
  apiGet<DocumentPage>("/api/v1/documents", new URLSearchParams({ status, page_size: String(pageSize) }));

/** The two write actions (ADR-038). Returns the HTTP status: 200 done, 404 unknown, 409 not allowed in this state. */
async function apiAction(method: "POST" | "DELETE", path: string): Promise<number> {
  const { baseUrl, key } = config();
  const res = await fetch(new URL(path, baseUrl), { method, headers: { "X-API-Key": key }, cache: "no-store" });
  if (![200, 404, 409].includes(res.status)) throw new ApiError(res.status, `API ${path} answered HTTP ${res.status}`);
  return res.status;
}

export const approveDocument = (id: number) => apiAction("POST", `/api/v1/documents/${id}/approve`);
export const deleteDocument = (id: number) => apiAction("DELETE", `/api/v1/documents/${id}`);
