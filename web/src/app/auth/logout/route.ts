// POST /auth/logout — deletes the session cookie. POST (not a link): a third-party page cannot log you out
// with an <img src="/auth/logout">, and the Origin check blocks cross-site forms.
import { cookies } from "next/headers";

import { isSameOrigin, seeOther } from "@/lib/http";
import { SESSION_COOKIE } from "@/lib/session";

export async function POST(request: Request) {
  if (!isSameOrigin(request.headers)) return new Response("Forbidden", { status: 403 });
  (await cookies()).delete(SESSION_COOKIE);
  return seeOther("/login?logged_out=1");
}
