// Proxy (called "middleware" before Next.js 16): code that runs BEFORE every matching request, before any
// page is rendered. It can let the request through, redirect it, or answer by itself.
// Here it is the gate of the dashboard (ADR-033): without a valid session cookie, a page request is
// redirected to /login — the page is never rendered, so the API is never called.
import { NextResponse, type NextRequest } from "next/server";

import { authConfig, safeNext } from "@/lib/credentials";
import { errorPage } from "@/lib/http";
import { SESSION_COOKIE, nowSeconds, verifySession } from "@/lib/session";

// reachable without a session: the login form, its handler, and the logout handler
const PUBLIC_PATHS = new Set(["/login", "/auth/login", "/auth/logout"]);

/** Next requires an absolute URL in a proxy redirect: built on the request's own origin. */
function redirectTo(request: NextRequest, location: string): NextResponse {
  return NextResponse.redirect(new URL(location, request.url), 307);
}

export async function proxy(request: NextRequest) {
  const config = authConfig(process.env);
  if (typeof config === "string") {
    // fail CLOSED: a missing or weak configuration must never mean "open dashboard"
    console.error(`dashboard locked: ${config}`);
    return errorPage(503, "Tableau de bord indisponible", "La configuration de l'accès est incomplète. Consultez les journaux du serveur.");
  }
  const { pathname, search, searchParams } = request.nextUrl;
  const session = await verifySession(request.cookies.get(SESSION_COOKIE)?.value, config.secret, nowSeconds());

  if (pathname === "/login" && session) return redirectTo(request, safeNext(searchParams.get("next")));
  if (PUBLIC_PATHS.has(pathname) || session) return NextResponse.next();

  if (request.method !== "GET" && request.method !== "HEAD") {
    return errorPage(401, "Connexion requise", "Votre session a expiré ou vous n'êtes pas connecté.");
  }
  const target = pathname + search;
  return redirectTo(request, target === "/" ? "/login" : `/login?next=${encodeURIComponent(target)}`);
}

export const config = {
  // everything except the built static files (no data in them), the icons and the healthcheck route
  matcher: ["/((?!_next/static|_next/image|favicon.ico|icon.svg|healthz).*)"],
};
