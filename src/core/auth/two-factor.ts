import "server-only";
import { createHash, randomBytes } from "node:crypto";
import { cookies } from "next/headers";
import { qrPath } from "@/modules/jobs/lib/qr";
import { newTotpSecret, otpauthUri, groupKey } from "./totp";
import { seal, sealSecret } from "./seal";

/**
 * Two-factor helpers for the server (standard 6.1 §5.7, DL-3120..3149): the remember-this-computer
 * cookie, a new authenticator key for set-up, and backup codes. The database decides who needs
 * which step; these only make and hash the secrets.
 */

/** The remember-this-computer cookie: a random token; only its SHA-256 hash is kept. */
export const TRUST_COOKIE = "hd_trust";

export const sha256 = (text: string) => createHash("sha256").update(text).digest("hex");

/** The hash of this browser's remember-this-computer token, or null. */
export async function trustHash(): Promise<string | null> {
  const token = (await cookies()).get(TRUST_COOKIE)?.value;
  return token && /^[A-Za-z0-9_-]{43}$/.test(token) ? sha256(token) : null;
}

/** A fresh token for remembering this computer; set it as the cookie when the database agreed. */
export function newTrustToken(): { token: string; hash: string } {
  const token = randomBytes(32).toString("base64url");
  return { token, hash: sha256(token) };
}

/** Sets the remember cookie for 30 days at most (the database holds the role's own end). */
export async function setTrustCookie(token: string): Promise<void> {
  (await cookies()).set(TRUST_COOKIE, token, {
    httpOnly: true,
    secure: process.env.NODE_ENV === "production",
    sameSite: "lax",
    path: "/",
    maxAge: 30 * 24 * 60 * 60,
  });
}

export interface AuthenticatorSetup {
  /** The key in groups of four, for typing by hand. */
  key: string;
  /** The QR code: squares per side and one SVG path. */
  qr: { size: number; d: string };
  /** The key encrypted by the server; sent back with the first code to confirm it. */
  sealed: string;
}

/** A new authenticator key for `account`, or null when the server has no key to seal it with. */
export function newAuthenticator(account: string): AuthenticatorSetup | null {
  const secret = sealSecret();
  if (!secret) return null;
  const plain = newTotpSecret();
  return {
    key: groupKey(plain),
    qr: qrPath(otpauthUri(plain, account)),
    sealed: seal(plain, secret),
  };
}

const BACKUP_ALPHABET = "abcdefghjkmnpqrstuvwxyz23456789";

/** Backup codes as people type them: lower case, no spaces or dashes. */
export const normaliseBackupCode = (code: string) => code.toLowerCase().replace(/[\s-]/g, "");

/** 10 new backup codes (xxxxx-xxxxx) and their hashes, for a Super Admin. */
export function newBackupCodes(): { codes: string[]; hashes: string[] } {
  const codes = Array.from({ length: 10 }, () => {
    const bytes = randomBytes(10);
    const chars = Array.from(bytes, (b) => BACKUP_ALPHABET[b % BACKUP_ALPHABET.length]).join("");
    return `${chars.slice(0, 5)}-${chars.slice(5)}`;
  });
  return { codes, hashes: codes.map((c) => sha256(normaliseBackupCode(c))) };
}
