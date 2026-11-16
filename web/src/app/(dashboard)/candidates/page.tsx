// Candidate list. The filters are a plain HTML form in GET: submitting it changes the URL, and the
// server renders the new list. No client-side state, no JavaScript needed to filter.
import type { Metadata } from "next";
import Link from "next/link";

import { Card, StatusBadge } from "@/components/ui";
import { getStats, getTaxonomies, listCandidates } from "@/lib/api";
import { formatYears, fullName, labelOf, languageName } from "@/lib/format";
import { LEVELS, PAGE_SIZES, type SearchParams, candidatesHref, parseCandidateQuery } from "@/lib/query";

export const metadata: Metadata = { title: "Candidats" };
export const dynamic = "force-dynamic";

const SORT_LABELS = {
  received_desc: "Plus récents",
  received_asc: "Plus anciens",
  name: "Nom",
  experience_desc: "Plus expérimentés",
} as const;

const field = "mt-1 w-full rounded border border-slate-300 bg-white px-2 py-1.5 text-sm";

export default async function CandidatesPage({ searchParams }: { searchParams: Promise<SearchParams> }) {
  const query = parseCandidateQuery(await searchParams);
  const [page, tax, stats] = await Promise.all([listCandidates(query), getTaxonomies(), getStats(1)]);

  return (
    <div className="space-y-6">
      <h1 className="text-2xl font-semibold">Candidats</h1>

      <Card>
        <form method="get" action="/candidates" className="grid gap-4 md:grid-cols-4" role="search">
          <label className="text-sm md:col-span-2">Nom ou titre
            <input name="q" defaultValue={query.q} maxLength={100} className={field} placeholder="ex. Rakoto, data analyst" />
          </label>
          <label className="text-sm md:col-span-2">Compétences (toutes requises, séparées par des virgules)
            <input name="skills" defaultValue={query.skills.join(", ")} className={field} placeholder="ex. python, docker" />
          </label>
          <fieldset className="text-sm md:col-span-4">
            <legend>Profils</legend>
            <div className="mt-1 flex flex-wrap gap-x-4 gap-y-1">
              {tax.profile_categories.map((p) => (
                <label key={p.code} className="inline-flex items-center gap-1">
                  <input type="checkbox" name="profile" value={p.code} defaultChecked={query.profiles.includes(p.code)} />
                  {p.label}
                </label>
              ))}
            </div>
          </fieldset>
          <label className="text-sm">Langue
            <select name="language" defaultValue={query.language ?? ""} className={field}>
              <option value="">Toutes</option>
              {stats.languages.map((l) => (
                <option key={l.language_code} value={l.language_code}>{languageName(l.language_code)}</option>
              ))}
            </select>
          </label>
          <label className="text-sm">Niveau minimal
            <select name="min_level" defaultValue={query.minLevel ?? ""} className={field}>
              <option value="">Indifférent</option>
              {LEVELS.map((l) => <option key={l} value={l}>{l === "native" ? "Natif" : l}</option>)}
            </select>
          </label>
          <label className="text-sm">Expérience minimale (ans)
            <input name="min_years" type="number" min={0} max={80} step={0.5} defaultValue={query.minYears} className={field} />
          </label>
          <label className="text-sm">Statut
            <select name="status" defaultValue={query.status ?? ""} className={field}>
              <option value="">Tous</option>
              <option value="done">Traité</option>
              <option value="needs_review">À vérifier</option>
            </select>
          </label>
          <label className="text-sm">Tri
            <select name="sort" defaultValue={query.sort} className={field}>
              {Object.entries(SORT_LABELS).map(([v, l]) => <option key={v} value={v}>{l}</option>)}
            </select>
          </label>
          <label className="text-sm">Par page
            <select name="page_size" defaultValue={query.pageSize} className={field}>
              {PAGE_SIZES.map((s) => <option key={s} value={s}>{s}</option>)}
            </select>
          </label>
          <div className="flex items-end gap-3 md:col-span-2">
            <button type="submit" className="rounded bg-indigo-600 px-4 py-2 text-sm text-white hover:bg-indigo-700">Filtrer</button>
            <Link href="/candidates" className="text-sm text-slate-600 underline">Réinitialiser</Link>
          </div>
        </form>
      </Card>

      <p className="text-sm text-slate-600" aria-live="polite">
        {page.total} candidat{page.total > 1 ? "s" : ""}
        {query.language && query.minLevel ? ` · ${languageName(query.language)} ≥ ${query.minLevel}` : ""}
      </p>

      {page.items.length === 0 ? (
        <Card><p className="text-slate-600">Aucun candidat ne correspond à ces filtres.</p></Card>
      ) : (
        <div className="overflow-x-auto rounded-lg border border-slate-200 bg-white shadow-sm">
          <table className="w-full text-left text-sm">
            <thead className="bg-slate-50 text-xs uppercase text-slate-500">
              <tr>
                <th scope="col" className="px-3 py-2">Nom</th>
                <th scope="col" className="px-3 py-2">Titre</th>
                <th scope="col" className="px-3 py-2">Profil</th>
                <th scope="col" className="px-3 py-2">Ville</th>
                <th scope="col" className="px-3 py-2 text-right">Expérience</th>
                <th scope="col" className="px-3 py-2 text-right">Âge</th>
                <th scope="col" className="px-3 py-2">Statut</th>
              </tr>
            </thead>
            <tbody>
              {page.items.map((c) => (
                <tr key={c.id} className="border-t border-slate-100 hover:bg-slate-50">
                  <td className="px-3 py-2">
                    <Link href={`/candidates/${c.id}`} className="font-medium text-indigo-700 hover:underline">
                      {fullName(c.first_name, c.last_name)}
                    </Link>
                  </td>
                  <td className="px-3 py-2 text-slate-700">{c.headline ?? "—"}</td>
                  <td className="px-3 py-2">{labelOf(tax.profile_categories, c.profile_category, "—")}</td>
                  <td className="px-3 py-2">{c.city ?? "—"}</td>
                  <td className="px-3 py-2 text-right tabular-nums">{formatYears(c.years_of_experience)}</td>
                  <td className="px-3 py-2 text-right tabular-nums">{c.age ?? "—"}</td>
                  <td className="px-3 py-2"><StatusBadge status={c.status} /></td>
                </tr>
              ))}
            </tbody>
          </table>
        </div>
      )}

      {page.pages > 1 && (
        <nav className="flex items-center justify-between text-sm" aria-label="Pagination">
          {query.page > 1
            ? <Link href={candidatesHref(query, { page: query.page - 1 })} className="text-indigo-700 underline">← Précédent</Link>
            : <span />}
          <span className="text-slate-600">Page {query.page} / {page.pages}</span>
          {query.page < page.pages
            ? <Link href={candidatesHref(query, { page: query.page + 1 })} className="text-indigo-700 underline">Suivant →</Link>
            : <span />}
        </nav>
      )}
    </div>
  );
}
