// "À traiter": the CVs to review (approve or delete) and the failed ones (shown only: they stay in failed/).
import type { Metadata } from "next";
import Link from "next/link";

import { ApproveButton, DeleteButton, FlashMessage } from "@/components/DocumentActions";
import { Card, PageHeader, StatusIcon } from "@/components/ui";
import { listDocuments } from "@/lib/api";
import { translateReason } from "@/lib/reasons";

export const metadata: Metadata = { title: "À traiter" };
export const dynamic = "force-dynamic";

const date = (iso: string) => new Date(iso).toLocaleString("fr-FR", { dateStyle: "medium", timeStyle: "short" });

export default async function ReviewPage({ searchParams }: { searchParams: Promise<Record<string, string | undefined>> }) {
  const { flash } = await searchParams;
  const [review, failed] = await Promise.all([listDocuments("needs_review"), listDocuments("failed")]);

  return (
    <div>
      <PageHeader title="À traiter"
                  subtitle="Relisez les CV signalés par l'extraction, puis validez-les ou supprimez-les." />
      <FlashMessage code={flash} />

      <Card title={`À vérifier · ${review.total}`}
            subtitle="L'extraction a signalé un doute. Ouvrez la fiche pour contrôler, puis validez ou supprimez.">
        {review.items.length === 0 ? (
          <p className="text-ink-2">Aucun CV à vérifier pour l&apos;instant.</p>
        ) : (
          <ul className="divide-y divide-line">
            {review.items.map((d) => (
              <li key={d.id} className="flex flex-wrap items-start gap-4 py-4 first:pt-0 last:pb-0">
                <div className="min-w-0 flex-1">
                  <p className="flex items-center gap-2">
                    <StatusIcon status="needs_review" size={16} />
                    {d.candidate_id
                      ? <Link href={`/candidates/${d.candidate_id}`} className="font-semibold text-ink hover:text-brand-dark">{d.candidate_name ?? d.file_name}</Link>
                      : <span className="font-semibold">{d.file_name}</span>}
                  </p>
                  <p className="mt-0.5 text-xs text-muted">{d.file_name} · reçu le {date(d.received_at)}</p>
                  <ul className="mt-2 list-disc space-y-0.5 pl-5 text-sm text-amber-900">
                    {d.reasons.map((r) => <li key={r} title={r}>{translateReason(r)}</li>)}
                  </ul>
                </div>
                <div className="flex shrink-0 items-start gap-2">
                  {d.candidate_id && (
                    <Link href={`/candidates/${d.candidate_id}`}
                          className="rounded-lg border border-line px-3 py-1.5 text-sm font-semibold text-ink-2 hover:bg-black/5 hover:text-ink">
                      Voir la fiche
                    </Link>
                  )}
                  <ApproveButton documentId={d.id} back="/review" />
                  <DeleteButton documentId={d.id} back="/review" name={d.candidate_name ?? d.file_name} />
                </div>
              </li>
            ))}
          </ul>
        )}
      </Card>

      <Card className="mt-6" title={`En échec · ${failed.total}`}
            subtitle="Aucune action nécessaire : chaque fichier reste rangé dans data/failed/, préfixé par son numéro de document.">
        {failed.items.length === 0 ? (
          <p className="text-ink-2">Aucun CV en échec.</p>
        ) : (
          <ul className="divide-y divide-line">
            {failed.items.map((d) => (
              <li key={d.id} className="py-3 first:pt-0 last:pb-0">
                <p className="flex items-center gap-2 font-semibold"><StatusIcon status="failed" size={16} />{d.file_name}</p>
                <p className="mt-0.5 text-xs text-muted">reçu le {date(d.received_at)} · <code>data/failed/{d.id}_{d.file_name}</code></p>
                {d.reasons.map((r) => <p key={r} title={r} className="mt-1 text-sm text-ink-2">{translateReason(r)}</p>)}
              </li>
            ))}
          </ul>
        )}
      </Card>
    </div>
  );
}
