// Signed session cookie (ADR-033). No session store: the cookie itself says who is logged in and until
// when, and an HMAC-SHA256 signature made with SESSION_SECRET proves the server issued it. Changing one
// character of the cookie (the user, the expiry…) breaks the signature. Rotating SESSION_SECRET logs
// everybody out. Web Crypto only: no dependency, and it runs in the proxy as in route handlers.

// One cookie name per environment: cookies ignore the port, so production (:3000) and test (:3001) opened in the
// same browser would otherwise overwrite each other's session (ADR-035).
export const SESSION_COOKIE = sessionCookieName(process.env.CV_ENV);

export function sessionCookieName(env: string | undefined): string {
  return env && env !== "prod" ? `cvp_session_${env.replace(/[^a-z0-9]/gi, "")}` : "cvp_session";
}
export const SESSION_TTL_SECONDS = 8 * 60 * 60;

export type Session = { user: string; iat: number; exp: number };

const encoder = new TextEncoder();

function toBase64Url(bytes: Uint8Array): string {
  let bin = "";
  for (const b of bytes) bin += String.fromCharCode(b);
  return btoa(bin).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
}

function fromBase64Url(text: string): Uint8Array<ArrayBuffer> | null {
  if (!/^[A-Za-z0-9_-]*$/.test(text)) return null;
  try {
    const bin = atob(text.replace(/-/g, "+").replace(/_/g, "/"));
    return Uint8Array.from(bin, (c) => c.charCodeAt(0));
  } catch {
    return null;
  }
}

function hmacKey(secret: string): Promise<CryptoKey> {
  return crypto.subtle.importKey("raw", encoder.encode(secret), { name: "HMAC", hash: "SHA-256" }, false,
                                 ["sign", "verify"]);
}

/** token = base64url(JSON payload) + "." + base64url(HMAC-SHA256(payload part)) */
export async function signSession(user: string, secret: string, nowSeconds: number,
                                  ttlSeconds = SESSION_TTL_SECONDS): Promise<string> {
  const session: Session = { user, iat: nowSeconds, exp: nowSeconds + ttlSeconds };
  const payload = toBase64Url(encoder.encode(JSON.stringify(session)));
  const signature = await crypto.subtle.sign("HMAC", await hmacKey(secret), encoder.encode(payload));
  return `${payload}.${toBase64Url(new Uint8Array(signature))}`;
}

/** The session if the token is authentic and not expired, else null. */
export async function verifySession(token: string | undefined, secret: string,
                                    nowSeconds: number): Promise<Session | null> {
  const [payload, signature, extra] = (token ?? "").split(".");
  if (!payload || !signature || extra !== undefined) return null;
  const sigBytes = fromBase64Url(signature);
  if (!sigBytes) return null;
  // subtle.verify compares in constant time
  const authentic = await crypto.subtle.verify("HMAC", await hmacKey(secret), sigBytes, encoder.encode(payload));
  if (!authentic) return null;
  const json = fromBase64Url(payload);
  if (!json) return null;
  try {
    const s = JSON.parse(new TextDecoder().decode(json)) as Partial<Session>;
    if (typeof s.user !== "string" || typeof s.iat !== "number" || typeof s.exp !== "number") return null;
    if (s.exp <= nowSeconds || s.iat > nowSeconds + 60) return null;   // expired, or issued "in the future"
    return { user: s.user, iat: s.iat, exp: s.exp };
  } catch {
    return null;
  }
}

export const nowSeconds = () => Math.floor(Date.now() / 1000);
