// POST /auth/login — checks the form, then sets the signed session cookie (ADR-033).
// A plain form POST (no Server Action): it works without JavaScript and can be tested with curl.
import { cookies } from "next/headers";

import { authConfig, checkCredentials, safeNext } from "@/lib/credentials";
import { FORBIDDEN_ORIGIN, errorPage, isSameOrigin, seeOther } from "@/lib/http";
import { THROTTLE_KEY, loginThrottle } from "@/lib/rate-limit";
import { SESSION_COOKIE, SESSION_TTL_SECONDS, nowSeconds, signSession } from "@/lib/session";

const FAILURE_DELAY_MS = 400; // slows down guessing, invisible for a human

export async function POST(request: Request) {
  const config = authConfig(process.env);
  if (typeof config === "string") return errorPage(503, "Tableau de bord indisponible", "La configuration de l'accès est incomplète. Consultez les journaux du serveur.");
  if (!isSameOrigin(request.headers)) return FORBIDDEN_ORIGIN();

  const form = await request.formData();
  const next = safeNext(String(form.get("next") ?? "/"));
  const back = (error: string) => seeOther(`/login?error=${error}${next === "/" ? "" : `&next=${encodeURIComponent(next)}`}`);

  const now = Date.now();
  if (loginThrottle.retryAfterMs(THROTTLE_KEY, now) > 0) return back("locked");

  const given = { user: String(form.get("username") ?? ""), password: String(form.get("password") ?? "") };
  if (!checkCredentials(given, config)) {
    loginThrottle.recordFailure(THROTTLE_KEY, now);
    await new Promise((r) => setTimeout(r, FAILURE_DELAY_MS));
    return back("invalid"); // same message for a wrong user or a wrong password
  }

  loginThrottle.reset(THROTTLE_KEY);
  (await cookies()).set(SESSION_COOKIE, await signSession(config.user, config.secret, nowSeconds()), {
    httpOnly: true,            // unreadable by JavaScript: an XSS cannot steal the session
    sameSite: "strict",        // never sent with a request started by another site
    path: "/",
    maxAge: SESSION_TTL_SECONDS,
    secure: new URL(request.url).protocol === "https:", // HTTPS-only cookie as soon as the site is served in HTTPS
  });
  return seeOther(next);
}
