// HTTP Basic authentication of the dashboard (ADR-032). Pure functions: used by src/proxy.ts, unit-tested.
//
// How Basic auth works: the server answers 401 + "WWW-Authenticate: Basic"; the browser shows its login box,
// then sends on EVERY request the header "Authorization: Basic base64(user:password)". Base64 is an
// encoding, not encryption: on a network, Basic auth needs HTTPS. Here the dashboard listens on 127.0.0.1.

export type Credentials = { user: string; password: string };

/** "Basic dXNlcjpwYXNz" → { user: "user", password: "pass" }; anything else → null. */
export function parseBasicAuth(header: string | null | undefined): Credentials | null {
  const match = header?.match(/^Basic\s+([A-Za-z0-9+/]+=*)\s*$/i);
  if (!match?.[1]) return null;
  let decoded: string;
  try {
    const bytes = Uint8Array.from(atob(match[1]), (c) => c.charCodeAt(0));
    decoded = new TextDecoder("utf-8", { fatal: true }).decode(bytes); // accented passwords are UTF-8
  } catch {
    return null;
  }
  const sep = decoded.indexOf(":"); // the user cannot contain ":", the password can
  if (sep < 0) return null;
  return { user: decoded.slice(0, sep), password: decoded.slice(sep + 1) };
}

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

export function isAuthorized(header: string | null | undefined, expected: Credentials): boolean {
  const given = parseBasicAuth(header);
  if (!given) return false;
  // both comparisons always run (no short-circuit that would reveal a right user name)
  const userOk = safeEqual(given.user, expected.user);
  const passwordOk = safeEqual(given.password, expected.password);
  return userOk && passwordOk;
}

export const MIN_PASSWORD_LENGTH = 16;

/** Expected credentials from the environment, or an error message if the configuration is unsafe. */
export function expectedCredentials(env: Record<string, string | undefined>): Credentials | string {
  const user = env.DASHBOARD_USER;
  const password = env.DASHBOARD_PASSWORD;
  if (!user || !password) return "DASHBOARD_USER and DASHBOARD_PASSWORD must be set";
  if (password.length < MIN_PASSWORD_LENGTH) {
    return `DASHBOARD_PASSWORD must be at least ${MIN_PASSWORD_LENGTH} characters`;
  }
  return { user, password };
}
