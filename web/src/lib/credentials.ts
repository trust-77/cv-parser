// Dashboard credentials and auth configuration (ADR-033). Pure functions, unit-tested.

export type Credentials = { user: string; password: string };
export type AuthConfig = Credentials & { secret: string };

export const MIN_PASSWORD_LENGTH = 16;
export const MIN_SECRET_LENGTH = 32;

/**
 * Constant-time comparison: always walks the longest string, so the response time does not tell an
 * attacker how many leading characters were right (a plain === stops at the first difference).
 */
export function safeEqual(a: string, b: string): boolean {
  const x = new TextEncoder().encode(a);
  const y = new TextEncoder().encode(b);
  let diff = x.length ^ y.length;
  for (let i = 0; i < Math.max(x.length, y.length); i++) {
    diff |= (x[i] ?? 0) ^ (y[i] ?? 0);
  }
  return diff === 0;
}

export function checkCredentials(given: Credentials, expected: Credentials): boolean {
  // both comparisons always run (no short-circuit that would reveal a right user name)
  const userOk = safeEqual(given.user, expected.user);
  const passwordOk = safeEqual(given.password, expected.password);
  return userOk && passwordOk;
}

/** Configuration from the environment, or an error message if it is missing or unsafe (fail closed). */
export function authConfig(env: Record<string, string | undefined>): AuthConfig | string {
  const { DASHBOARD_USER: user, DASHBOARD_PASSWORD: password, SESSION_SECRET: secret } = env;
  if (!user || !password) return "DASHBOARD_USER and DASHBOARD_PASSWORD must be set";
  if (password.length < MIN_PASSWORD_LENGTH) return `DASHBOARD_PASSWORD must be at least ${MIN_PASSWORD_LENGTH} characters`;
  if (!secret || secret.length < MIN_SECRET_LENGTH) return `SESSION_SECRET must be at least ${MIN_SECRET_LENGTH} characters`;
  return { user, password, secret };
}

/**
 * Where to go after login: only a path of THIS site. "//evil.example" or "https://…" would turn the login
 * page into an open redirect (a phishing helper), so anything else falls back to "/".
 */
export function safeNext(next: string | null | undefined): string {
  if (!next || !next.startsWith("/") || next.startsWith("//") || next.startsWith("/\\")) return "/";
  if (next.startsWith("/login") || next.startsWith("/auth/")) return "/";
  return next;
}
