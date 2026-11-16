import { describe, expect, it } from "vitest";

import { isSameOrigin } from "./http";

describe("isSameOrigin (CSRF)", () => {
  const h = (origin: string | null, host: string | null) =>
    new Headers(Object.fromEntries([["origin", origin], ["host", host]].filter(([, v]) => v !== null)) as Record<string, string>);
  it("accepts a form posted from this site", () => expect(isSameOrigin(h("http://localhost:3000", "localhost:3000"))).toBe(true));
  it("rejects another site", () => expect(isSameOrigin(h("https://evil.example", "localhost:3000"))).toBe(false));
  it("rejects a missing Origin", () => expect(isSameOrigin(h(null, "localhost:3000"))).toBe(false));
  it("rejects a malformed Origin", () => expect(isSameOrigin(h("null", "localhost:3000"))).toBe(false));
});
