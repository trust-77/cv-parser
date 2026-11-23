import { describe, expect, it } from "vitest";

import { withFlash } from "./flash";

describe("withFlash", () => {
  it("adds the flash code", () => expect(withFlash("/review", "deleted")).toBe("/review?flash=deleted"));
  it("keeps the other parameters and replaces an old flash", () =>
    expect(withFlash("/candidates?skills=python&flash=approved", "deleted")).toBe("/candidates?skills=python&flash=deleted"));
});
