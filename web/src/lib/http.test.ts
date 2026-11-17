import { describe, expect, it } from "vitest";

import { isSameOrigin } from "./http";

describe("isSameOrigin (CSRF)", () => {
  const h = (origin: string | null, host: string | null) =>
    new Headers(Object.fromEntries([["origin", origin], ["host", host]].filter(([, v]) => v !== null)) as Record<string, string>);
  it("accepts a form posted from this site", () => expect(isSameOrigin(h("http://localhost:3000", "localhost:3000"))).toBe(true));
  it("rejects another site", () => expect(isSameOrigin(h("https://evil.example", "localhost:3000"))).toBe(false));
  it("rejects a missing Origin", () => expect(isSameOrigin(h(null, "localhost:3000"))).toBe(false));
  it("rejects a malformed Origin", () => expect(isSameOrigin(h("ht!tp://x", "localhost:3000"))).toBe(false));

  // what a real browser sends when the page's Referrer-Policy hides the origin: "Origin: null"
  const browser = (origin: string | null, site: string | null) =>
    new Headers(Object.fromEntries([["origin", origin], ["host", "localhost:3000"], ["sec-fetch-site", site]]
      .filter(([, v]) => v !== null)) as Record<string, string>);
  it("accepts Origin: null when the browser says the request is same-origin", () =>
    expect(isSameOrigin(browser("null", "same-origin"))).toBe(true));
  it("rejects Origin: null from another site", () => expect(isSameOrigin(browser("null", "cross-site"))).toBe(false));
  it("rejects Origin: null without Sec-Fetch-Site", () => expect(isSameOrigin(browser("null", null))).toBe(false));
  it("a real Origin wins over Sec-Fetch-Site", () =>
    expect(isSameOrigin(browser("https://evil.example", "same-origin"))).toBe(false));
});
