import { describe, expect, it } from "vitest";

import { LoginThrottle } from "./rate-limit";

describe("LoginThrottle", () => {
  const MIN = 60_000;

  it("locks after 5 failures in the window, then frees up as they age", () => {
    const t = new LoginThrottle(5, 5 * MIN);
    for (let i = 0; i < 4; i++) t.recordFailure("k", i * 1000);
    expect(t.retryAfterMs("k", 4000)).toBe(0);           // 4 failures: still allowed
    t.recordFailure("k", 4000);
    expect(t.retryAfterMs("k", 5000)).toBe(5 * MIN - 5000); // 5th failure: locked until the 1st one is 5 min old
    expect(t.retryAfterMs("k", 5 * MIN + 1)).toBe(0);    // the oldest failure left the window
  });

  it("a successful login resets the counter", () => {
    const t = new LoginThrottle(2, MIN);
    t.recordFailure("k", 0);
    t.recordFailure("k", 1);
    expect(t.retryAfterMs("k", 2)).toBeGreaterThan(0);
    t.reset("k");
    expect(t.retryAfterMs("k", 3)).toBe(0);
  });

  it("keys are independent", () => {
    const t = new LoginThrottle(1, MIN);
    t.recordFailure("a", 0);
    expect(t.retryAfterMs("a", 1)).toBeGreaterThan(0);
    expect(t.retryAfterMs("b", 1)).toBe(0);
  });
});
