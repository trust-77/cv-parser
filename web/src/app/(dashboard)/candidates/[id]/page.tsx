// Candidate detail (server component).
import type { Metadata } from "next";
import Link from "next/link";
import { notFound } from "next/navigation";

import { Card, StatusBadge } from "@/components/ui";
import { getCandidate, getTaxonomies } from "@/lib/api";
import { formatPartialDate, formatPeriod, formatYears, fullName, labelOf, languageName } from "@/lib/format";

export const dynamic = "force-dynamic";
// the title would put the candidate's name in the browser history and tab list: keep it neutral
export const metadata: Metadata = { title: "Fiche candidat" };

type Props = { params: Promise<{ id: string }> };

function parseId(raw: string): number | null {
  return /^[1-9]\d{0,17}$/.test(raw) ? Number(raw) : null;
}

function Field({ label, children }: { label: string; children: React.ReactNode }) {
  return (
    <div>
      <dt className="text-xs uppercase text-slate-500">{label}</dt>
      <dd className="mt-0.5 break-words">{children ?? "—"}</dd>
    </div>
  );
}

function ExternalLink({ url }: { url: string | null }) {
  if (!url) return null;
  // URLs are stored as printed in the CV (often without https://)
  const href = /^https?:\/\//i.test(url) ? url : `https://${url}`;
  return <a href={href} target="_blank" rel="noopener noreferrer" className="text-indigo-700 underline">{url}</a>;
}

export default async function CandidatePage({ params }: Props) {
  const id = parseId((await params).id);
  if (id === null) notFound();
  const [c, tax] = await Promise.all([getCandidate(id), getTaxonomies()]);
  const place = (l: { city: string | null; country: string | null }) => [l.city, l.country].filter(Boolean).join(", ");

  return (
    <div className="space-y-6">
      <Link href="/candidates" className="text-sm text-indigo-700 underline">← Liste des candidats</Link>

      <div className="flex flex-wrap items-start justify-between gap-4">
        <div>
          <h1 className="text-2xl font-semibold">{fullName(c.first_name, c.last_name)}</h1>
          <p className="text-slate-600">{c.headline ?? "Sans titre"}</p>
        </div>
        <StatusBadge status={c.document.status} />
      </div>

      {c.document.review_reasons.length > 0 && (
        <div className="rounded-lg border border-amber-300 bg-amber-50 p-4 text-sm" role="note">
          <p className="font-medium text-amber-900">À vérifier :</p>
          <ul className="mt-1 list-disc pl-5 text-amber-900">
            {c.document.review_reasons.map((r) => <li key={r}>{r}</li>)}
          </ul>
        </div>
      )}

      <Card title="Profil">
        <dl className="grid gap-4 text-sm sm:grid-cols-2 md:grid-cols-4">
          <Field label="Catégorie">{labelOf(tax.profile_categories, c.profile_category)}</Field>
          <Field label="Expérience (hors stages)">{formatYears(c.years_of_experience)}</Field>
          <Field label="Expérience (stages inclus)">{formatYears(c.years_of_experience_incl_internships)}</Field>
          <Field label="Âge">{c.age !== null ? `${c.age} ans` : "inconnu"}</Field>
          <Field label="Localisation">{place(c.location) || null}</Field>
          <Field label="Email">{c.contact.email && <a href={`mailto:${c.contact.email}`} className="text-indigo-700 underline">{c.contact.email}</a>}</Field>
          <Field label="Téléphone">{c.contact.phone}</Field>
          <Field label="Liens">
            {[c.contact.linkedin_url, c.contact.github_url, c.contact.website_url].some(Boolean) ? (
              <span className="flex flex-col">
                <ExternalLink url={c.contact.linkedin_url} />
                <ExternalLink url={c.contact.github_url} />
                <ExternalLink url={c.contact.website_url} />
              </span>
            ) : null}
          </Field>
        </dl>
        {c.summary && <p className="mt-4 text-sm text-slate-700">{c.summary}</p>}
      </Card>

      <div className="grid gap-4 md:grid-cols-3">
        <Card title="Expériences" className="md:col-span-2">
          {c.experiences.length === 0 ? <p className="text-sm text-slate-500">Aucune.</p> : (
            <ol className="space-y-4">
              {c.experiences.map((e, i) => (
                <li key={i} className="border-l-2 border-indigo-200 pl-3 text-sm">
                  <p className="font-medium">{e.job_title ?? "Poste non précisé"}{e.company ? ` · ${e.company}` : ""}</p>
                  <p className="text-slate-500">
                    {formatPeriod(e.start_date, e.end_date, e.is_current, e.period_raw)}
                    {e.employment_type ? ` · ${labelOf(tax.employment_types, e.employment_type)}` : ""}
                    {place(e.location) ? ` · ${place(e.location)}` : ""}
                  </p>
                  {e.description && <p className="mt-1 text-slate-700">{e.description}</p>}
                  {e.technologies.length > 0 && <p className="mt-1 text-xs text-slate-500">{e.technologies.join(" · ")}</p>}
                </li>
              ))}
            </ol>
          )}
        </Card>

        <Card title="Compétences">
          <ul className="flex flex-wrap gap-1.5">
            {c.skills.map((s) => (
              // the normalized name is shown, the name written in the CV is in the tooltip
              <li key={s.name} title={`Écrit dans le CV : ${s.raw_name} · ${labelOf(tax.skill_categories, s.category)}`}
                  className={`rounded-full px-2 py-0.5 text-xs ${s.is_curated ? "bg-indigo-50 text-indigo-800" : "bg-slate-100 text-slate-700"}`}>
                {s.name}
              </li>
            ))}
          </ul>
          <h3 className="mt-4 text-xs font-semibold uppercase text-slate-500">Langues</h3>
          <ul className="mt-1 text-sm">
            {c.languages.map((l, i) => (
              <li key={i} className="flex justify-between py-0.5">
                <span>{l.language_code ? languageName(l.language_code) : l.name}</span>
                <span className="text-slate-600" title={l.level_raw ? `Écrit : ${l.level_raw}` : undefined}>
                  {l.level ? labelOf(tax.language_levels, l.level) : (l.level_raw ?? "—")}
                </span>
              </li>
            ))}
          </ul>
        </Card>
      </div>

      <div className="grid gap-4 md:grid-cols-2">
        <Card title="Formations">
          <ol className="space-y-3 text-sm">
            {c.educations.map((e, i) => (
              <li key={i}>
                <p className="font-medium">{[e.degree, e.field_of_study].filter(Boolean).join(" · ")}</p>
                <p className="text-slate-500">
                  {[e.institution, formatPeriod(e.start_date, e.end_date, e.is_current, e.period_raw)].filter(Boolean).join(" · ")}
                </p>
              </li>
            ))}
          </ol>
        </Card>
        <Card title="Certifications, projets, intérêts">
          <ul className="space-y-1 text-sm">
            {c.certifications.map((x, i) => (
              <li key={i}>{x.name}{x.issuer ? ` · ${x.issuer}` : ""}{x.issued_date ? ` · ${formatPartialDate(x.issued_date)}` : ""}</li>
            ))}
            {c.projects.map((p, i) => (
              <li key={`p${i}`}>Projet : {p.name ?? p.description}{p.url ? <> · <ExternalLink url={p.url} /></> : null}</li>
            ))}
          </ul>
          {c.interests.length > 0 && <p className="mt-2 text-sm text-slate-600">Intérêts : {c.interests.join(", ")}</p>}
        </Card>
      </div>

      <p className="text-xs text-slate-500">
        Document n° {c.document.id} · reçu le {new Date(c.document.received_at).toLocaleDateString("fr-FR")} ·
        extrait par {c.extraction.llm_model} (prompt {c.extraction.prompt_version})
        {c.extraction.is_replay ? " · données réingérées sans appel LLM" : ""}
      </p>
    </div>
  );
}
