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
