// Small helpers for the auth route handlers.

/**
 * CSRF protection: a POST must come from a page of this site. Another site can make the browser POST here,
 * but it cannot fake the headers the BROWSER sets:
 *   - Origin: the site of the page that sent the form (but "null" under some referrer policies);
 *   - Sec-Fetch-Site: "same-origin" | "same-site" | "cross-site" | "none" (forbidden header, set by the browser).
 * Origin is checked first; when it is "null" or missing, Sec-Fetch-Site must say "same-origin".
 */
export function isSameOrigin(headers: Headers): boolean {
  const origin = headers.get("origin");
  const host = headers.get("host");
  if (origin && origin !== "null") {
    try {
      return host !== null && new URL(origin).host === host;
    } catch {
      return false;
    }
  }
  return headers.get("sec-fetch-site") === "same-origin";
}

/** 303 See Other: after a POST, the browser follows with a GET (no "resend the form?" on reload). */
export function seeOther(location: string): Response {
  return new Response(null, { status: 303, headers: { Location: location } });
}

/**
 * Minimal French error page for the few answers given BEFORE any page renders (proxy, auth routes): the platform
 * speaks French everywhere (ADR-036). The status code is kept: it is what security checks rely on.
 */
export function errorPage(status: number, title: string, message: string): Response {
  const esc = (t: string) => t.replace(/[&<>"]/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;" })[c]!);
  const html = `<!doctype html><html lang="fr"><head><meta charset="utf-8"><title>${esc(title)} · CV Parser</title>
<meta name="viewport" content="width=device-width,initial-scale=1"><meta name="robots" content="noindex">
<style>body{margin:0;min-height:100vh;display:grid;place-items:center;background:#f9f9f7;color:#0f1b2d;
font-family:system-ui,sans-serif}main{max-width:28rem;padding:2rem;text-align:center}h1{margin:0 0 .5rem}
p{color:#52514e;line-height:1.5}a{color:#1c5cab}</style></head>
<body><main><h1>${esc(title)}</h1><p>${esc(message)}</p><p><a href="/login">Retour à la page de connexion</a></p></main></body></html>`;
  return new Response(html, { status, headers: { "Content-Type": "text/html; charset=utf-8" } });
}

export const FORBIDDEN_ORIGIN = () => errorPage(403, "Requête refusée",
  "Cette demande ne provient pas d'une page du tableau de bord. Rechargez la page de connexion et réessayez.");
