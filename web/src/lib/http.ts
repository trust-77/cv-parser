// Small helpers for the auth route handlers.

/**
 * CSRF protection: a POST must come from a page of this site. Browsers always send Origin on a form POST;
 * another site can make the browser POST here, but cannot fake the Origin header.
 */
export function isSameOrigin(headers: Headers): boolean {
  const origin = headers.get("origin");
  const host = headers.get("host");
  if (!origin || !host) return false;
  try {
    return new URL(origin).host === host;
  } catch {
    return false;
  }
}

/** 303 See Other: after a POST, the browser follows with a GET (no "resend the form?" on reload). */
export function seeOther(location: string): Response {
  return new Response(null, { status: 303, headers: { Location: location } });
}
