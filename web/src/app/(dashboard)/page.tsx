// Overview (server component): the statistics are fetched on the server, with the API key,
// then only the numbers go to the chart components in the browser.
import Link from "next/link";

import { BarChartView, StackedLevelsChart, type Datum } from "@/components/charts";
import { Card, StatCard } from "@/components/ui";
import { getStats, getTaxonomies } from "@/lib/api";
import { STATUS_LABELS, formatPercent, labelOf, languageName } from "@/lib/format";

export const dynamic = "force-dynamic"; // always the current state of the database

export default async function OverviewPage() {
  const [stats, tax] = await Promise.all([getStats(10), getTaxonomies()]); // in parallel
  const byStatus = Object.fromEntries(stats.documents_by_status.map((s) => [s.key, s.count]));
  const unknownAge = stats.age_brackets.find((b) => b.key === null)?.count ?? 0;

  const profiles: Datum[] = stats.profiles
    .filter((p) => p.count > 0)
    .map((p) => ({ label: p.label ?? "Non déterminé", value: p.count, muted: p.key === null }));
  const skills: Datum[] = stats.top_skills.map((s) => ({ label: s.name, value: s.count }));
  const brackets = (rows: typeof stats.age_brackets, unit: string): Datum[] =>
    rows.map((b) => ({ label: b.key ? `${b.key} ${unit}` : "Inconnu", value: b.count, muted: b.key === null }));

  const levels = [...tax.language_levels.map((l) => ({ key: l.code, label: l.code === "native" ? "Natif" : l.code })),
                  { key: "unknown", label: "Niveau inconnu" }];
  const languageRows = stats.languages.slice(0, 8).map((lang) => ({
    label: languageName(lang.language_code),
    ...Object.fromEntries(lang.levels.map((l) => [l.key ?? "unknown", l.count])),
  }));

  return (
    <div className="space-y-6">
      <h1 className="text-2xl font-semibold">Vue d&apos;ensemble</h1>

      <div className="grid grid-cols-2 gap-4 md:grid-cols-4">
        <StatCard label="Candidats" value={stats.candidates_total} />
        <StatCard label={STATUS_LABELS.needs_review!} value={byStatus.needs_review ?? 0} hint="extraction à relire" />
        <StatCard label={STATUS_LABELS.failed!} value={byStatus.failed ?? 0} hint="PDF illisible, scanné ou erreur" />
        <StatCard label="Âge inconnu" value={formatPercent(stats.unknown_age_share)}
                  hint={`${unknownAge} CV sans date de naissance`} />
      </div>

      {stats.candidates_total === 0 ? (
        <Card><p className="text-slate-600">Aucun CV traité pour l&apos;instant : déposez un PDF dans <code>data/inbox/</code>.</p></Card>
      ) : (
        <div className="grid gap-4 md:grid-cols-2">
          <Card title="Profils">
            <BarChartView data={profiles} horizontal caption="Nombre de candidats par catégorie de profil" />
          </Card>
          <Card title="Compétences les plus fréquentes">
            <BarChartView data={skills} horizontal height={300} caption="Les 10 compétences normalisées les plus fréquentes" />
          </Card>
          <Card title="Langues et niveaux">
            <StackedLevelsChart rows={languageRows} levels={levels} caption="Candidats par langue et par niveau CECRL" />
          </Card>
          <Card title="Tranches d'âge">
            <BarChartView data={brackets(stats.age_brackets, "ans")} caption="Candidats par tranche d'âge" />
          </Card>
          <Card title="Années d'expérience (hors stages)">
            <BarChartView data={brackets(stats.experience_brackets, "ans")} caption="Candidats par tranche d'ancienneté" />
          </Card>
          <Card title="Documents par statut">
            <ul className="divide-y divide-slate-100 text-sm">
              {stats.documents_by_status.map((s) => (
                <li key={s.key} className="flex justify-between py-1.5">
                  <span>{STATUS_LABELS[s.key ?? ""] ?? s.key}</span>
                  <span className="tabular-nums">{s.count}</span>
                </li>
              ))}
            </ul>
            <Link href="/candidates?status=needs_review" className="mt-3 inline-block text-sm text-indigo-700 underline">
              Voir les CV à vérifier
            </Link>
          </Card>
        </div>
      )}
      <p className="text-xs text-slate-500">
        Catégories : {tax.profile_categories.length} profils fermés (« {labelOf(tax.profile_categories, "other")} » inclus).
        Les âges et anciennetés sont calculés, jamais extraits.
      </p>
    </div>
  );
}
