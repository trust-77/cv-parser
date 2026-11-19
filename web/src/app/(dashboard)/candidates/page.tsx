// Candidate list v2: filters in a sticky side panel (instant), removable chips for the active filters,
// sortable columns, numbered pagination. Everything is a link or a GET form: the URL is the state.
import type { Metadata } from "next";
import Link from "next/link";

import { CandidateExplorer, type FilterOptions } from "@/components/CandidateExplorer";
import { FlashMessage } from "@/components/DocumentActions";
import { Card, PageHeader, StatusBadge } from "@/components/ui";
import { getSkills, getStats, getTaxonomies, listCandidates } from "@/lib/api";
import { STATUS_LABELS, formatYears, fullName, labelOf, languageName } from "@/lib/format";
import { type CandidateQuery, type SearchParams, activeFilters, candidatesHref, parseCandidateQuery, sortHref } from "@/lib/query";

export const metadata: Metadata = { title: "Candidats" };
export const dynamic = "force-dynamic";

function SortHeader({ query, column, label, className = "" }: {
  query: CandidateQuery; column: "name" | "experience" | "received"; label: string; className?: string;
}) {
  const active = (column === "name" && query.sort === "name") || (column === "experience" && query.sort === "experience_desc")
    || (column === "received" && query.sort.startsWith("received"));
  const ascending = query.sort === "name" || query.sort === "received_asc";
  return (
    <th scope="col" aria-sort={active ? (ascending ? "ascending" : "descending") : "none"} className={`whitespace-nowrap px-3 py-3 ${className}`}>
      <Link href={sortHref(query, column)} scroll={false}
            className={`inline-flex items-center gap-1 hover:text-ink ${active ? "text-ink" : ""}`}>
        {label}<span aria-hidden="true" className={active ? "text-brand" : "opacity-30"}>{active && ascending ? "↑" : "↓"}</span>
      </Link>
    </th>
  );
}

function pageWindow(current: number, last: number): (number | "…")[] {
  const pages = new Set([1, last, current - 1, current, current + 1].filter((p) => p >= 1 && p <= last));
  const out: (number | "…")[] = [];
  [...pages].sort((a, b) => a - b).forEach((p, i, arr) => { if (i && p - arr[i - 1]! > 1) out.push("…"); out.push(p); });
  return out;
}

export default async function CandidatesPage({ searchParams }: { searchParams: Promise<SearchParams> }) {
  const sp = await searchParams;
  const query = parseCandidateQuery(sp);
  const [page, tax, stats, skills] = await Promise.all([listCandidates(query), getTaxonomies(), getStats(1), getSkills()]);

  const options: FilterOptions = {
    profiles: stats.profiles.filter((p) => p.key && p.count > 0).map((p) => ({ code: p.key!, label: p.label ?? p.key!, count: p.count })),
    languages: stats.languages.map((l) => ({ code: l.language_code, label: languageName(l.language_code), count: l.candidates })),
    skills,
  };
  const chips = activeFilters(query, {
    profile: (c) => labelOf(tax.profile_categories, c), language: languageName, status: (s) => STATUS_LABELS[s] ?? s,
  });
  const first = (query.page - 1) * query.pageSize + 1;

  return (
    <div>
      <PageHeader title="Candidats" subtitle="Filtrez par compétences, profil, langue ou expérience : la liste se met à jour à chaque changement." />
      <FlashMessage code={typeof sp.flash === "string" ? sp.flash : undefined} />
      <CandidateExplorer query={query} options={options}>
        <div className="mb-3 flex flex-wrap items-center gap-2">
          <p className="mr-2 text-sm text-ink" aria-live="polite">
            <span className="text-2xl font-bold">{page.total}</span> candidat{page.total > 1 ? "s" : ""}
            {page.total > 0 && <span className="text-ink-2"> · {first}–{first + page.items.length - 1}</span>}
          </p>
          {chips.map((c) => (
            <Link key={c.key} href={c.href} scroll={false} aria-label={`Retirer le filtre ${c.label}`}
                  className="inline-flex items-center gap-1.5 rounded-full border border-brand/30 bg-brand/5 py-1 pl-3 pr-2 text-sm text-brand-dark hover:bg-brand/10">
              {c.label}<span aria-hidden="true" className="text-base leading-none">×</span>
            </Link>
          ))}
          {chips.length > 1 && <Link href={candidatesHref(parseCandidateQuery({}), { sort: query.sort })} className="text-sm text-ink-2 underline">Tout effacer</Link>}
        </div>

        {page.items.length === 0 ? (
          <Card>
            <p className="text-ink">Aucun candidat ne correspond à ces filtres.</p>
            <p className="mt-1 text-sm text-ink-2">Retirez un filtre ci-dessus, ou <Link href="/candidates" className="text-brand-dark underline">effacez-les tous</Link>.</p>
          </Card>
        ) : (
          <div className="overflow-x-auto rounded-xl border border-line bg-white shadow-[0_1px_2px_rgba(15,27,45,0.04)]">
            <table className="w-full text-left text-sm">
              <thead className="border-b border-line text-xs font-semibold uppercase tracking-[0.06em] text-ink-2">
                <tr>
                  <SortHeader query={query} column="name" label="Candidat" />
                  <th scope="col" className="whitespace-nowrap px-3 py-3">Profil</th>
                  <th scope="col" className="whitespace-nowrap px-3 py-3">Ville</th>
                  <SortHeader query={query} column="experience" label="Expérience" className="text-right" />
                  <th scope="col" className="whitespace-nowrap px-3 py-3 text-right">Âge</th>
                  <th scope="col" className="whitespace-nowrap px-3 py-3">Statut</th>
                  <SortHeader query={query} column="received" label="Reçu" className="text-right" />
                </tr>
              </thead>
              <tbody>
                {page.items.map((c) => (
                  <tr key={c.id} className="group border-t border-line first:border-t-0 hover:bg-page">
                    <td className="px-3 py-3">
                      <Link href={`/candidates/${c.id}`} className="font-semibold text-ink group-hover:text-brand-dark">
                        {fullName(c.first_name, c.last_name)}
                      </Link>
                      <p className="text-xs text-ink-2">{c.headline ?? "—"}</p>
                    </td>
                    <td className="px-3 py-3">{labelOf(tax.profile_categories, c.profile_category, "—")}</td>
                    <td className="px-3 py-3 text-ink-2">{c.city ?? "—"}</td>
                    <td className="px-3 py-3 text-right tabular-nums">{formatYears(c.years_of_experience)}</td>
                    <td className="px-3 py-3 text-right tabular-nums">{c.age ?? "—"}</td>
                    <td className="px-3 py-3"><StatusBadge status={c.status} /></td>
                    <td className="whitespace-nowrap px-3 py-3 text-right tabular-nums text-ink-2">{new Date(c.received_at).toLocaleDateString("fr-FR")}</td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        )}

        {page.pages > 1 && (
          <nav className="mt-4 flex items-center justify-center gap-1 text-sm" aria-label="Pagination">
            {query.page > 1 && <Link href={candidatesHref(query, { page: query.page - 1 })} className="rounded-md px-3 py-1.5 hover:bg-black/5">← Précédent</Link>}
            {pageWindow(query.page, page.pages).map((p, i) => p === "…"
              ? <span key={`gap${i}`} className="px-2 text-muted">…</span>
              : <Link key={p} href={candidatesHref(query, { page: p })} aria-current={p === query.page ? "page" : undefined}
                      className={`min-w-9 rounded-md px-3 py-1.5 text-center tabular-nums ${p === query.page ? "bg-ink text-white" : "hover:bg-black/5"}`}>{p}</Link>)}
            {query.page < page.pages && <Link href={candidatesHref(query, { page: query.page + 1 })} className="rounded-md px-3 py-1.5 hover:bg-black/5">Suivant →</Link>}
          </nav>
        )}
      </CandidateExplorer>
    </div>
  );
}
