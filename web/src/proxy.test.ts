import { NextRequest } from "next/server";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";

import { SESSION_COOKIE, nowSeconds, signSession } from "@/lib/session";
import { proxy } from "@/proxy";

const SECRET = "0123456789abcdef0123456789abcdef";

const request = (path: string, init: { cookie?: string; method?: string } = {}) =>
  new NextRequest(`http://localhost:3000${path}`, {
    method: init.method ?? "GET",
    headers: init.cookie ? { cookie: `${SESSION_COOKIE}=${init.cookie}` } : {},
  });

describe("proxy (the gate in front of every page)", () => {
  beforeEach(() => {
    vi.stubEnv("DASHBOARD_USER", "toky");
    vi.stubEnv("DASHBOARD_PASSWORD", "0123456789abcdef");
    vi.stubEnv("SESSION_SECRET", SECRET);
  });
  afterEach(() => vi.unstubAllEnvs());

  it("redirects a page request without session to /login, remembering where to come back", async () => {
    const res = await proxy(request("/candidates?skills=python"));
    expect(res.status).toBe(307);
    expect(res.headers.get("location")).toBe("http://localhost:3000/login?next=%2Fcandidates%3Fskills%3Dpython");
    expect((await proxy(request("/"))).headers.get("location")).toBe("http://localhost:3000/login");
  });

  it("lets a valid session through", async () => {
    const res = await proxy(request("/candidates", { cookie: await signSession("toky", SECRET, nowSeconds()) }));
    expect(res.headers.get("x-middleware-next")).toBe("1"); // = NextResponse.next(): continue to the page
  });

  it("treats a forged or expired cookie as no session", async () => {
    const expired = await signSession("toky", SECRET, nowSeconds() - 9 * 3600);
    expect((await proxy(request("/", { cookie: expired }))).status).toBe(307);
    expect((await proxy(request("/", { cookie: "forged.cookie" }))).status).toBe(307);
  });

  it("leaves the login page and the auth handlers public", async () => {
    for (const p of ["/login", "/auth/login", "/auth/logout"]) {
      expect((await proxy(request(p, { method: p === "/login" ? "GET" : "POST" }))).headers.get("x-middleware-next")).toBe("1");
    }
  });

  it("sends an already logged-in user away from /login, to a safe destination only", async () => {
    const cookie = await signSession("toky", SECRET, nowSeconds());
    expect((await proxy(request("/login?next=%2Fcandidates", { cookie }))).headers.get("location")).toBe("http://localhost:3000/candidates");
    expect((await proxy(request("/login?next=%2F%2Fevil.example", { cookie }))).headers.get("location")).toBe("http://localhost:3000/");
  });

  it("answers 401 (not a redirect) to a non-GET request without session", async () => {
    expect((await proxy(request("/candidates", { method: "POST" }))).status).toBe(401);
  });

  it("stays locked (503) when the configuration is unsafe", async () => {
    vi.stubEnv("SESSION_SECRET", "");
    vi.spyOn(console, "error").mockImplementation(() => {});
    expect((await proxy(request("/", { cookie: "x" }))).status).toBe(503);
  });
});
