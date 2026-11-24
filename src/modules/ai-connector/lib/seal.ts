import { createCipheriv, createDecipheriv, hkdfSync, randomBytes } from "node:crypto";

// The AI connector's tokens (DL-1003). An assistant holds HomeDesk's own random tokens; the
// Supabase sign-in behind each one is stored sealed (AES-256-GCM) with a key made from that token
// alone, so the stored value is useless to anyone who does not also hold the token. HomeDesk
// keeps only the token's hash, so nothing stored can rebuild the key.

const SALT = "homedesk-ai-connector-v1";

/** 32 random bytes as 43 web-safe characters. */
export function newToken(): string {
  return randomBytes(32).toString("base64url");
}

export function isToken(v: unknown): v is string {
  return typeof v === "string" && /^[A-Za-z0-9_-]{43}$/.test(v);
}

function keyFor(token: string, purpose: string): Buffer {
  return Buffer.from(hkdfSync("sha256", Buffer.from(token, "utf8"), SALT, purpose, 32));
}

/** Seals a small JSON value with a key made from the token. */
export function seal(token: string, purpose: string, value: unknown): string {
  const iv = randomBytes(12);
  const cipher = createCipheriv("aes-256-gcm", keyFor(token, purpose), iv);
  const body = Buffer.concat([cipher.update(JSON.stringify(value), "utf8"), cipher.final()]);
  return Buffer.concat([iv, cipher.getAuthTag(), body]).toString("base64url");
}

/** Opens a sealed value, or null when the token or the value is wrong. */
export function unseal<T>(token: string, purpose: string, sealed: string): T | null {
  try {
    const raw = Buffer.from(sealed, "base64url");
    if (raw.length < 29) return null;
    const decipher = createDecipheriv("aes-256-gcm", keyFor(token, purpose), raw.subarray(0, 12));
    decipher.setAuthTag(raw.subarray(12, 28));
    const text = Buffer.concat([decipher.update(raw.subarray(28)), decipher.final()]).toString(
      "utf8",
    );
    return JSON.parse(text) as T;
  } catch {
    return null;
  }
}

/** The expiry (seconds since 1970) inside a sign-in token the server has just been given. */
export function tokenExpiry(jwt: string): number | null {
  const part = jwt.split(".")[1];
  if (!part) return null;
  try {
    const exp = (JSON.parse(Buffer.from(part, "base64url").toString("utf8")) as { exp?: unknown })
      .exp;
    return typeof exp === "number" ? exp : null;
  } catch {
    return null;
  }
}
