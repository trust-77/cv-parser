// Overview (server component): statistics fetched on the server with the API key; only the numbers go to the
// chart components in the browser. Every chart links to the candidate list, filtered (click or table link).
import { type BarDatum, ColumnChart, HBarChart, type StackGroup, type StackRow, StackedRowsChart } from "@/components/charts";
import { Card, PageHeader, StatCard, StatusIcon } from "@/components/ui";
import { getStats } from "@/lib/api";
import { STATUS_LABELS, formatPercent, languageName } from "@/lib/format";
import { LEVEL_GROUPS, ORDINAL_4, ORDINAL_5, UNKNOWN, groupLevels } from "@/lib/palette";

export const dynamic = "force-dynamic"; // always the current state of the database

// French plural: 0 and 1 take the singular ("0 candidat", "1 candidat", "2 candidats")
const plural = (n: number) => (n > 1 ? "s" : "");

const AGE_LABELS: Record<string, string> = { "<25": "< 25", "25-34": "25–34", "35-44": "35–44", "45-54": "45–54", "55+": "55 +" };
const EXP_MIN: Record<string, number | undefined> = { "<2": undefined, "2-5": 2, "5-10": 5, "10+": 10 };

export default async function OverviewPage() {
  const stats = await getStats(10);
  const total = stats.candidates_total;
  const byStatus = Object.fromEntries(stats.documents_by_status.map((s) => [s.key, s.count]));
  const documents = stats.documents_by_status.reduce((n, s) => n + s.count, 0);
  const unknownAge = stats.age_brackets.find((b) => b.key === null)?.count ?? 0;

  const profiles: BarDatum[] = stats.profiles
    .filter((p) => p.count > 0)
    .map((p) => ({ key: p.key ?? "unknown", label: p.label ?? "Non déterminé", value: p.count,
                   href: p.key ? `/candidates?profile=${p.key}` : undefined, color: p.key ? undefined : UNKNOWN }))
    .sort((a, b) => b.value - a.value || a.label.localeCompare(b.label));
  const skills: BarDatum[] = stats.top_skills.map((s) => ({
    key: s.name, label: s.name, value: s.count, href: `/candidates?skills=${encodeURIComponent(s.name)}` }));

  const ages: BarDatum[] = stats.age_brackets.map((b, i) => ({
    key: b.key ?? "unknown", label: b.key ? AGE_LABELS[b.key] ?? b.key : "Inconnu", value: b.count,
    color: b.key ? ORDINAL_5[i] : UNKNOWN, hint: b.key ? "ans" : "date de naissance absente du CV" }));
  const experience: BarDatum[] = stats.experience_brackets.map((b, i) => {
    const min = b.key ? EXP_MIN[b.key] : undefined;
    return { key: b.key ?? "unknown", label: b.key ? `${b.key.replace("-", "–")} ans` : "Inconnue", value: b.count,
             color: b.key ? ORDINAL_4[i] : UNKNOWN, href: min !== undefined ? `/candidates?min_years=${min}` : undefined,
             hint: min !== undefined ? `Le filtre de la liste : au moins ${min} ans` : b.key ? undefined : "aucune expérience datée" };
  });

  const groups: StackGroup[] = [...LEVEL_GROUPS.map((g, i) => ({ key: g.key, label: g.label, color: ORDINAL_4[i]! })),
                                { key: "unknown", label: "Niveau non précisé", color: UNKNOWN }];
  const languages: StackRow[] = stats.languages.slice(0, 8).map((lang) => ({
    key: lang.language_code, label: languageName(lang.language_code), href: `/candidates?language=${lang.language_code}`,
    detail: "Détail : " + lang.levels.map((l) => `${l.key === "native" ? "natif" : l.key ?? "?"} ${l.count}`).join(" · "),
    ...groupLevels(lang.levels),
  }));

  return (
    <div>
      <PageHeader title="Vue d'ensemble"
                  subtitle={`${total} candidat${plural(total)} structuré${plural(total)} à partir de ${documents} document${plural(documents)} reçu${plural(documents)} · données en direct`} />

      <div className="grid grid-cols-2 gap-4 lg:grid-cols-5">
        <StatCard label="Candidats" value={total} hint="CV structurés et en base" href="/candidates" />
        <StatCard label={STATUS_LABELS.done!} value={byStatus.done ?? 0} status="done" hint="sans alerte" href="/candidates?status=done" />
        <StatCard label={STATUS_LABELS.needs_review!} value={byStatus.needs_review ?? 0} status="needs_review"
                  hint="extraction à relire" href="/candidates?status=needs_review" />
        <StatCard label={STATUS_LABELS.failed!} value={byStatus.failed ?? 0} status="failed" hint="PDF illisible, scanné ou erreur" />
        <StatCard label="Âge inconnu" value={total ? formatPercent(stats.unknown_age_share) : "—"}
                  hint={total ? `${unknownAge} CV sans date de naissance` : "aucun candidat pour l'instant"} />
      </div>

      {total === 0 ? (
        <Card className="mt-6"><p className="text-ink-2">Aucun CV traité pour l&apos;instant : déposez un PDF dans <code>data/inbox/</code>.</p></Card>
      ) : (
        <div className="mt-6 grid gap-6 lg:grid-cols-2">
          <Card title="Profils" subtitle="Catégorie dominante de chaque candidat · cliquez une barre pour filtrer">
            <HBarChart data={profiles} total={total} caption="Nombre de candidats par catégorie de profil" />
          </Card>
          <Card title="Compétences les plus fréquentes" subtitle="Noms normalisés (alias fusionnés) · top 10">
            <HBarChart data={skills} total={total} caption="Les 10 compétences les plus fréquentes" />
          </Card>
          <Card title="Langues" subtitle="Candidats par langue et groupe de niveau CECRL · légende cliquable">
            <StackedRowsChart rows={languages} groups={groups} caption="Candidats par langue et par groupe de niveau" />
          </Card>
          <Card title="Âge" subtitle="Calculé depuis la date de naissance, jamais extrait">
            <ColumnChart data={ages} total={total} caption="Candidats par tranche d'âge" height={220} />
          </Card>
          <Card title="Expérience professionnelle" subtitle="Hors stages · union des périodes · cliquez pour filtrer">
            <ColumnChart data={experience} total={total} caption="Candidats par tranche d'expérience" height={220} />
          </Card>
          <Card title="Documents par statut" subtitle="Tous les fichiers déposés, y compris ceux sans candidat">
            <ul className="grid gap-2 sm:grid-cols-2">
              {stats.documents_by_status.map((s) => (
                <li key={s.key} className="flex items-center gap-2 rounded-lg bg-page px-3 py-2">
                  <StatusIcon status={s.key ?? ""} />
                  <span className="text-sm text-ink-2">{STATUS_LABELS[s.key ?? ""] ?? s.key}</span>
                  <span className="ml-auto font-semibold tabular-nums">{s.count}</span>
                </li>
              ))}
            </ul>
          </Card>
        </div>
      )}
    </div>
  );
}
