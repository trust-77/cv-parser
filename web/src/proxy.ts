// Proxy (called "middleware" before Next.js 16): code that runs BEFORE every matching request, before
// any page is rendered. It can let the request through, redirect it, or answer by itself.
// Here it is the gate of the dashboard: no valid Basic credentials → 401, the page is never rendered,
// so the API is never called (ADR-032).
import { NextResponse, type NextRequest } from "next/server";

import { expectedCredentials, isAuthorized } from "@/lib/basic-auth";

export function proxy(request: NextRequest) {
  const expected = expectedCredentials(process.env);
  if (typeof expected === "string") {
    // fail CLOSED: a missing or weak password must never mean "open dashboard"
    console.error(`dashboard locked: ${expected}`);
    return new NextResponse("Dashboard not configured", { status: 503 });
  }
  if (!isAuthorized(request.headers.get("authorization"), expected)) {
    return new NextResponse("Authentication required", {
      status: 401,
      headers: { "WWW-Authenticate": 'Basic realm="CV Parser", charset="UTF-8"' },
    });
  }
  return NextResponse.next();
}

export const config = {
  // everything except the built static files (no data in them), the favicon and the healthcheck route
  matcher: ["/((?!_next/static|_next/image|favicon.ico|healthz).*)"],
};
