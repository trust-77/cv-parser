import { NextRequest } from "next/server";
import { afterEach, describe, expect, it, vi } from "vitest";

import { proxy } from "@/proxy";

import { expectedCredentials, isAuthorized, parseBasicAuth, safeEqual } from "./basic-auth";

const basic = (user: string, password: string) =>
  "Basic " + btoa(String.fromCharCode(...new TextEncoder().encode(`${user}:${password}`)));

describe("parseBasicAuth", () => {
  it("decodes user and password, the password may contain ':' and UTF-8", () => {
    expect(parseBasicAuth(basic("toky", "a:b:é"))).toEqual({ user: "toky", password: "a:b:é" });
  });
  it.each([null, "", "Bearer abc", "Basic", "Basic !!!", "Basic " + btoa("no-colon")])("rejects %s", (h) => {
    expect(parseBasicAuth(h)).toBeNull();
  });
});

describe("safeEqual", () => {
  it("compares strings, lengths included", () => {
    expect(safeEqual("secret", "secret")).toBe(true);
    expect(safeEqual("secret", "secreT")).toBe(false);
    expect(safeEqual("secret", "secret2")).toBe(false);
    expect(safeEqual("", "")).toBe(true);
  });
});

describe("isAuthorized", () => {
  const expected = { user: "toky", password: "0123456789abcdef" };
  it("accepts only the right user AND password", () => {
    expect(isAuthorized(basic("toky", "0123456789abcdef"), expected)).toBe(true);
    expect(isAuthorized(basic("toky", "wrong-password!!"), expected)).toBe(false);
    expect(isAuthorized(basic("admin", "0123456789abcdef"), expected)).toBe(false);
    expect(isAuthorized(null, expected)).toBe(false);
  });
});

describe("expectedCredentials", () => {
  it("refuses a missing or weak configuration", () => {
    expect(expectedCredentials({})).toMatch(/must be set/);
    expect(expectedCredentials({ DASHBOARD_USER: "u", DASHBOARD_PASSWORD: "change-me" })).toMatch(/at least 16/);
    expect(expectedCredentials({ DASHBOARD_USER: "u", DASHBOARD_PASSWORD: "x".repeat(16) }))
      .toEqual({ user: "u", password: "x".repeat(16) });
  });
});

describe("proxy (the gate in front of every page)", () => {
  afterEach(() => vi.unstubAllEnvs());
  const request = (auth?: string) =>
    new NextRequest("http://localhost:3000/candidates", auth ? { headers: { authorization: auth } } : {});

  it("answers 401 with a Basic challenge when no credentials are sent", () => {
    vi.stubEnv("DASHBOARD_USER", "toky");
    vi.stubEnv("DASHBOARD_PASSWORD", "0123456789abcdef");
    const res = proxy(request());
    expect(res.status).toBe(401);
    expect(res.headers.get("www-authenticate")).toBe('Basic realm="CV Parser", charset="UTF-8"');
  });
  it("lets the request through with the right credentials", () => {
    vi.stubEnv("DASHBOARD_USER", "toky");
    vi.stubEnv("DASHBOARD_PASSWORD", "0123456789abcdef");
    const res = proxy(request(basic("toky", "0123456789abcdef")));
    expect(res.status).toBe(200);
    expect(res.headers.get("x-middleware-next")).toBe("1"); // = NextResponse.next(): continue to the page
  });
  it("stays locked (503) when the password is not configured", () => {
    vi.stubEnv("DASHBOARD_USER", "toky");
    vi.stubEnv("DASHBOARD_PASSWORD", "");
    vi.spyOn(console, "error").mockImplementation(() => {});
    expect(proxy(request(basic("toky", ""))).status).toBe(503);
  });
});
