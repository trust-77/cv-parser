import { describe, expect, it } from "vitest";

import { SESSION_TTL_SECONDS, sessionCookieName, signSession, verifySession } from "./session";

const SECRET = "0123456789abcdef0123456789abcdef";
const NOW = 1_800_000_000;

describe("signed session", () => {
  it("round-trips: a token we signed is accepted, with its user and expiry", async () => {
    const token = await signSession("toky", SECRET, NOW);
    expect(await verifySession(token, SECRET, NOW + 10)).toEqual({ user: "toky", iat: NOW, exp: NOW + SESSION_TTL_SECONDS });
  });

  it("expires after 8 hours", async () => {
    const token = await signSession("toky", SECRET, NOW);
    expect(await verifySession(token, SECRET, NOW + SESSION_TTL_SECONDS - 1)).not.toBeNull();
    expect(await verifySession(token, SECRET, NOW + SESSION_TTL_SECONDS)).toBeNull();
  });

  it("rejects a token signed with another secret (e.g. after rotating SESSION_SECRET)", async () => {
    const token = await signSession("toky", "another-secret-another-secret-123", NOW);
    expect(await verifySession(token, SECRET, NOW)).toBeNull();
  });

  it("rejects a tampered payload: changing the expiry breaks the signature", async () => {
    const token = await signSession("toky", SECRET, NOW);
    const [, sig] = token.split(".");
    const forged = btoa(JSON.stringify({ user: "toky", iat: NOW, exp: NOW + 10 ** 9 })).replace(/=+$/, "")
      .replace(/\+/g, "-").replace(/\//g, "_");
    expect(await verifySession(`${forged}.${sig}`, SECRET, NOW)).toBeNull();
  });

  it.each([undefined, "", "abc", "a.b.c", "!!!.???", "e30.AAAA"])("rejects malformed token %s", async (t) => {
    expect(await verifySession(t, SECRET, NOW)).toBeNull();
  });

  it("rejects a token issued in the future", async () => {
    const token = await signSession("toky", SECRET, NOW + 3600);
    expect(await verifySession(token, SECRET, NOW)).toBeNull();
  });
});

describe("session cookie name", () => {
  it("is distinct per environment (cookies ignore the port)", () => {
    expect(sessionCookieName(undefined)).toBe("cvp_session");
    expect(sessionCookieName("prod")).toBe("cvp_session");
    expect(sessionCookieName("test")).toBe("cvp_session_test");
  });
});
