import "server-only";

import { createCipheriv, createDecipheriv, hkdfSync, randomBytes } from "node:crypto";

/**
 * Encrypts the authenticator key (standard 6.1 §5.7, DL-3123) before it reaches the database:
 * AES-256-GCM with a key derived (HKDF-SHA256, own label) from TWO_FACTOR_KEY when it is set,
 * else from the server's Supabase secret key. Format "v1.<iv>.<ciphertext+tag>" in base64url.
 * Changing that key means people set up their authenticator again (an admin resets them).
 */
const keyOf = (secret: string) =>
  Buffer.from(hkdfSync("sha256", secret, "homedesk", "authenticator-secret-v1", 32));

/** The server-only secret the authenticator keys are sealed with; null when none is set. */
export function sealSecret(): string | null {
  return (
    process.env.TWO_FACTOR_KEY ||
    process.env.SUPABASE_SECRET_KEY ||
    process.env.SUPABASE_SERVICE_ROLE_KEY ||
    null
  );
}

export function seal(plain: string, secret: string): string {
  const iv = randomBytes(12);
  const c = createCipheriv("aes-256-gcm", keyOf(secret), iv);
  const body = Buffer.concat([c.update(plain, "utf8"), c.final(), c.getAuthTag()]);
  return `v1.${iv.toString("base64url")}.${body.toString("base64url")}`;
}

export function unseal(sealed: string, secret: string): string | null {
  const [v, ivText, bodyText] = sealed.split(".");
  if (v !== "v1" || !ivText || !bodyText) return null;
  try {
    const body = Buffer.from(bodyText, "base64url");
    const d = createDecipheriv("aes-256-gcm", keyOf(secret), Buffer.from(ivText, "base64url"));
    d.setAuthTag(body.subarray(body.length - 16));
    return Buffer.concat([d.update(body.subarray(0, body.length - 16)), d.final()]).toString(
      "utf8",
    );
  } catch {
    return null;
  }
}
