import "server-only";
import { createHmac, timingSafeEqual } from "node:crypto";
import { t } from "@/core/i18n";
import { sendEmail } from "./email";

/**
 * Supabase's Send Email Hook (standard 6.1 §11.6 point 3, DL-3850). Supabase Auth passes each of
 * its own emails (confirm email, password reset, magic link, email change, invite, notices) to
 * POST /api/auth/send-email instead of sending it. This checks the call really came from Supabase
 * (the hook secret, Standard Webhooks signing), builds the email and sends it through the one
 * sender module (src/core/auth/email.ts) and the same Zoho CPaaS key. Supabase's own SMTP stays off.
 *
 * HomeDesk staff and platform sign-ins use hidden addresses (s.<hex>@login.homedesk.invalid,
 * DL-030), so for them nothing is sent: the hook answers "done" and the email is dropped. HomeDesk
 * sign-in never relies on Supabase's emails; its own codes go out from src/core/auth/sign-in.ts.
 */

const TOLERANCE_SECONDS = 5 * 60;
/**
 * Supabase waits only a few seconds for the hook: each email gets two tries of at most 1.5 seconds,
 * and the emails of one call go out together, so a call ends within about 3 seconds.
 */
const HOOK_TRY_MS = 1_500;

type Verified = { ok: true; body: unknown } | { ok: false; status: 401 | 503 };

/** The secret as Supabase shows it ("v1,whsec_<base64>"), as key bytes; null when unusable. */
function secretBytes(raw: string | undefined): Buffer | null {
  if (!raw) return null;
  const b64 = raw
    .trim()
    .replace(/^v1,/, "")
    .replace(/^whsec_/, "");
  if (!/^[A-Za-z0-9+/]+={0,2}$/.test(b64)) return null;
  const key = Buffer.from(b64, "base64");
  return key.length >= 16 ? key : null;
}

/**
 * Checks the Standard Webhooks signature Supabase puts on every hook call: an HMAC-SHA256 of
 * "<webhook-id>.<webhook-timestamp>.<body>" with the hook secret, sent as "v1,<base64>" (several
 * may be listed, space separated), and a timestamp no more than 5 minutes away.
 */
export function verifyHookCall(
  rawBody: string,
  headers: Headers,
  secret: string | undefined = process.env.SEND_EMAIL_HOOK_SECRET,
  nowSeconds: number = Math.floor(Date.now() / 1000),
): Verified {
  const key = secretBytes(secret);
  if (!key) return { ok: false, status: 503 };
  const id = headers.get("webhook-id");
  const ts = headers.get("webhook-timestamp");
  const sigs = headers.get("webhook-signature");
  if (!id || !ts || !sigs || !/^\d{1,12}$/.test(ts)) return { ok: false, status: 401 };
  if (Math.abs(nowSeconds - Number(ts)) > TOLERANCE_SECONDS) return { ok: false, status: 401 };
  const expected = createHmac("sha256", key).update(`${id}.${ts}.${rawBody}`).digest();
  const match = sigs.split(" ").some((part) => {
    const [version, value] = part.split(",", 2);
    if (version !== "v1" || !value) return false;
    const given = Buffer.from(value, "base64");
    return given.length === expected.length && timingSafeEqual(given, expected);
  });
  if (!match) return { ok: false, status: 401 };
  try {
    return { ok: true, body: JSON.parse(rawBody) };
  } catch {
    return { ok: false, status: 401 };
  }
}

interface HookPayload {
  user?: { email?: string; new_email?: string };
  email_data?: {
    token?: string;
    token_hash?: string;
    token_new?: string;
    token_hash_new?: string;
    redirect_to?: string;
    email_action_type?: string;
    old_email?: string;
  };
}

export interface HookEmail {
  to: string;
  subject: string;
  text: string;
}

const WITH_LINK = new Set(["signup", "invite", "magiclink", "recovery", "email_change"]);
const CODE_ONLY = new Set(["email", "reauthentication"]);

/** True for HomeDesk's hidden sign-in addresses, and any other address that can never receive mail. */
export function isUndeliverable(address: string): boolean {
  return /\.invalid$/i.test(address.trim()) || !/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(address.trim());
}

function verifyLink(tokenHash: string, type: string, redirectTo: string | undefined): string {
  const base = (process.env.NEXT_PUBLIC_SUPABASE_URL ?? "").replace(/\/+$/, "");
  const url = new URL(`${base}/auth/v1/verify`);
  url.searchParams.set("token", tokenHash);
  url.searchParams.set("type", type);
  const site = process.env.NEXT_PUBLIC_SITE_URL;
  const redirect = redirectTo || site;
  if (redirect) url.searchParams.set("redirect_to", redirect);
  return url.toString();
}

function one(to: string, type: string, code: string, link: string): HookEmail {
  return {
    to,
    subject: t(`access.authEmail.subject.${type}`),
    text: t(`access.authEmail.body.${type}`, { code, link }),
  };
}

/**
 * The emails one hook call asks for. Usually one; two for a secure email change (the current and
 * the new address each get their own code). Supabase's field names for the email change are
 * reversed: token + token_hash_new go to the current address, token_new + token_hash to the new one.
 */
export function emailsFor(payload: unknown): HookEmail[] {
  const p = (payload ?? {}) as HookPayload;
  const d = p.email_data ?? {};
  const type = String(d.email_action_type ?? "");
  const email = String(p.user?.email ?? "");
  const newEmail = String(p.user?.new_email ?? "");
  const token = String(d.token ?? "");

  if (type === "email_change") {
    const out: HookEmail[] = [];
    if (d.token_hash_new && token && email)
      out.push(one(email, type, token, verifyLink(d.token_hash_new, type, d.redirect_to)));
    if (d.token_hash && (newEmail || !d.token_hash_new)) {
      const code = String(d.token_new || (d.token_hash_new ? "" : token));
      out.push(one(newEmail || email, type, code, verifyLink(d.token_hash, type, d.redirect_to)));
    }
    return out;
  }
  if (WITH_LINK.has(type))
    return [one(email, type, token, verifyLink(String(d.token_hash ?? ""), type, d.redirect_to))];
  if (CODE_ONLY.has(type)) return [one(email, type, token, "")];
  // A changed address is told to the old one: the new one may belong to whoever changed it.
  if (type === "email_changed_notification")
    return [one(String(d.old_email || email), "notice", "", "")];
  if (type.endsWith("_notification")) return [one(email, "notice", "", "")];
  return [];
}

export type HookOutcome =
  | { status: 200; body: Record<string, never> }
  | { status: 401 | 500 | 503; body: { error: { http_code: number; message: string } } };

function failure(status: 401 | 500 | 503, message: string): HookOutcome {
  return { status, body: { error: { http_code: status, message } } };
}

/** Handles one hook call end to end. Never logs an address, a code or a link. */
export async function handleSendEmailHook(rawBody: string, headers: Headers): Promise<HookOutcome> {
  const v = verifyHookCall(rawBody, headers);
  if (!v.ok)
    return failure(v.status, v.status === 503 ? "hook_not_configured" : "invalid_signature");

  if (!process.env.NEXT_PUBLIC_SUPABASE_URL) return failure(503, "hook_not_configured");

  const callId = headers.get("webhook-id") ?? "";
  const emails = emailsFor(v.body).filter((e) => !isUndeliverable(e.to));
  const results = await Promise.all(
    emails.map((e, i) =>
      sendEmail(e, {
        timeoutMs: HOOK_TRY_MS,
        kind: "supabase_auth",
        // The call's own id, so an email in Zoho's logs can be matched to Supabase's call.
        reference: `supabase-hook:${callId}:${i}`,
      }),
    ),
  );
  // Supabase reads any answer but 200 or 202 as a failed email, and tells the person so itself.
  if (results.some((r) => !r.sent)) return failure(500, t("access.authEmail.failed"));
  return { status: 200, body: {} };
}
