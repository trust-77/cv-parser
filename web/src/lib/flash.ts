// One-shot confirmation after an action: the route handler redirects to "<back>?flash=<code>" (ADR-038).
export const FLASH: Record<string, { tone: "success" | "error"; text: string }> = {
  approved: { tone: "success", text: "CV validé : il passe en « Traité »." },
  deleted: { tone: "success", text: "CV supprimé définitivement (données et fichier PDF)." },
  conflict: { tone: "error", text: "Action impossible : ce CV a changé d'état entre-temps. La page est à jour." },
  not_found: { tone: "error", text: "Ce CV n'existe plus." },
};

/** "/review" + "deleted" → "/review?flash=deleted" (an existing flash is replaced, other parameters kept). */
export function withFlash(path: string, flash: string): string {
  const url = new URL(path, "http://local");
  url.searchParams.set("flash", flash);
  return url.pathname + url.search;
}
