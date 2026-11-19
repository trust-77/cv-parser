// Action buttons of a processed CV (server component: plain forms, they work without JavaScript).
// Deleting asks for a confirmation IN the page (<details>), never with a browser alert.
import { FLASH } from "@/lib/flash";

const btn = "inline-flex items-center gap-1.5 rounded-lg px-3 py-1.5 text-sm font-semibold transition";

export function ApproveButton({ documentId, back }: { documentId: number; back: string }) {
  return (
    <form method="post" action={`/actions/documents/${documentId}/approve`}>
      <input type="hidden" name="back" value={back} />
      <button type="submit" className={`${btn} bg-emerald-600 text-white hover:bg-emerald-700`}>
        <svg viewBox="0 0 20 20" className="h-4 w-4" aria-hidden="true"><path d="M5 10.5l3 3 7-7" fill="none" stroke="currentColor" strokeWidth="2.4" strokeLinecap="round" strokeLinejoin="round" /></svg>
        Valider
      </button>
    </form>
  );
}

export function DeleteButton({ documentId, back, label = "Supprimer", name }: {
  documentId: number; back: string; label?: string; name: string;
}) {
  return (
    <details className="group relative">
      <summary className={`${btn} cursor-pointer list-none border border-red-200 bg-white text-red-700 hover:bg-red-50 [&::-webkit-details-marker]:hidden`}>
        <svg viewBox="0 0 20 20" className="h-4 w-4" aria-hidden="true"><path d="M5 6h10M8 6V4h4v2M7 6l.7 10h4.6L13 6" fill="none" stroke="currentColor" strokeWidth="1.8" strokeLinecap="round" strokeLinejoin="round" /></svg>
        {label}
      </summary>
      <div role="dialog" aria-label={`Confirmer la suppression de ${name}`}
           className="absolute right-0 z-30 mt-2 w-72 rounded-xl border border-red-200 bg-white p-4 text-sm shadow-xl">
        <p className="font-semibold text-ink">Supprimer définitivement ?</p>
        <p className="mt-1 text-ink-2">« {name} » : la fiche, l&apos;historique et le fichier PDF seront effacés. Cette action est irréversible.</p>
        <form method="post" action={`/actions/documents/${documentId}/delete`} className="mt-3">
          <input type="hidden" name="back" value={back} />
          <button type="submit" className={`${btn} w-full justify-center bg-red-600 text-white hover:bg-red-700`}>
            Oui, supprimer
          </button>
        </form>
        <p className="mt-2 text-center text-xs text-muted">Pour annuler, cliquez de nouveau sur « {label} ».</p>
      </div>
    </details>
  );
}

export function FlashMessage({ code }: { code: string | undefined }) {
  const f = code ? FLASH[code] : undefined;
  if (!f) return null;
  return (
    <p role={f.tone === "error" ? "alert" : "status"}
       className={`mb-6 rounded-lg border px-4 py-3 text-sm ${f.tone === "error"
         ? "border-red-200 bg-red-50 text-red-800" : "border-emerald-200 bg-emerald-50 text-emerald-900"}`}>
      {f.text}
    </p>
  );
}
