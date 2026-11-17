import { describe, expect, it } from "vitest";

import { authConfig, checkCredentials, safeEqual, safeNext } from "./credentials";

const SECRET = "s".repeat(32);

describe("safeEqual", () => {
  it("compares strings, lengths included", () => {
    expect(safeEqual("secret", "secret")).toBe(true);
    expect(safeEqual("secret", "secreT")).toBe(false);
    expect(safeEqual("secret", "secret2")).toBe(false);
    expect(safeEqual("", "")).toBe(true);
    expect(safeEqual("é", "é")).toBe(true);
  });
});

describe("checkCredentials", () => {
  const expected = { user: "toky", password: "0123456789abcdef" };
  it("accepts only the right user AND password", () => {
    expect(checkCredentials({ user: "toky", password: "0123456789abcdef" }, expected)).toBe(true);
    expect(checkCredentials({ user: "toky", password: "wrong-password!!" }, expected)).toBe(false);
    expect(checkCredentials({ user: "admin", password: "0123456789abcdef" }, expected)).toBe(false);
    expect(checkCredentials({ user: "", password: "" }, expected)).toBe(false);
  });
});

describe("authConfig (fail closed)", () => {
  const ok = { DASHBOARD_USER: "u", DASHBOARD_PASSWORD: "x".repeat(16), SESSION_SECRET: SECRET };
  it("refuses a missing or weak configuration", () => {
    expect(authConfig({})).toMatch(/must be set/);
    expect(authConfig({ ...ok, DASHBOARD_PASSWORD: "change-me" })).toMatch(/PASSWORD must be at least 16/);
    expect(authConfig({ ...ok, SESSION_SECRET: "short" })).toMatch(/SESSION_SECRET must be at least 32/);
    expect(authConfig({ ...ok, SESSION_SECRET: undefined })).toMatch(/SESSION_SECRET/);
  });
  it("returns the configuration when safe", () => {
    expect(authConfig(ok)).toEqual({ user: "u", password: "x".repeat(16), secret: SECRET });
  });
});

describe("safeNext (no open redirect)", () => {
  it.each([
    ["/candidates?skills=python", "/candidates?skills=python"],
    ["/candidates/12", "/candidates/12"],
    ["//evil.example/x", "/"],
    ["/\\evil.example", "/"],
    ["https://evil.example", "/"],
    ["javascript:alert(1)", "/"],
    ["/login?next=/x", "/"],
    ["/auth/logout", "/"],
    [null, "/"],
  ])("%s → %s", (input, out) => expect(safeNext(input)).toBe(out));
});
