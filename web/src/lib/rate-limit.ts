// Brute-force protection of the login (ADR-033): at most `maxFailures` failed logins per sliding window.
// In memory: enough for ONE server process (our container). Several instances would need a shared store.

export class LoginThrottle {
  private failures = new Map<string, number[]>();

  constructor(private readonly maxFailures = 5, private readonly windowMs = 5 * 60_000) {}

  private recent(key: string, now: number): number[] {
    const list = (this.failures.get(key) ?? []).filter((t) => now - t < this.windowMs);
    if (list.length) this.failures.set(key, list);
    else this.failures.delete(key);
    return list;
  }

  /** 0 if a login attempt is allowed now, else the milliseconds to wait. */
  retryAfterMs(key: string, now: number): number {
    const list = this.recent(key, now);
    if (list.length < this.maxFailures) return 0;
    return this.windowMs - (now - list[list.length - this.maxFailures]!);
  }

  recordFailure(key: string, now: number): void {
    this.failures.set(key, [...this.recent(key, now), now]);
  }

  reset(key: string): void {
    this.failures.delete(key);
  }
}

// One shared instance for the server process. The key is global, not per IP: the dashboard listens on
// 127.0.0.1 without a reverse proxy, so there is no trustworthy client IP (X-Forwarded-For can be forged).
export const loginThrottle = new LoginThrottle();
export const THROTTLE_KEY = "global";
