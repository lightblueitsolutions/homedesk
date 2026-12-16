import "server-only";
import { randomUUID } from "node:crypto";
import { mkdir, writeFile } from "node:fs/promises";
import path from "node:path";
import { t } from "@/core/i18n";

/**
 * Sends every HomeDesk email (codes, links, alerts, Supabase auth emails). Behind one interface so the provider
 * can be chosen later (assumption 01-23): nothing real is sent until a provider is configured.
 *
 * Provider: Resend (Ibrahim, DL-029). Setup steps: docs/email-setup.md.
 *
 *   EMAIL_PROVIDER unset       -> Resend when RESEND_API_KEY and EMAIL_FROM are both set,
 *                                 otherwise "none": nothing is sent and code sign-in reports it
 *   EMAIL_PROVIDER=resend      -> Resend's HTTP API with RESEND_API_KEY and EMAIL_FROM
 *   EMAIL_PROVIDER=none        -> never send (switch off without removing the key)
 *   EMAIL_PROVIDER=test-outbox -> writes each message to HOMEDESK_TEST_OUTBOX_DIR (tests only,
 *                                 refused on a production deployment)
 */
export interface EmailMessage {
  to: string;
  subject: string;
  text: string;
  /**
   * The company's support contact (standard v4.1 §2.3), added at the foot of the text. Leave out
   * for HomeDesk's own platform emails, or when the company has not given one.
   */
  support?: SupportFooter | null;
}

export interface SupportFooter {
  name: string;
  email: string;
  phone: string;
}

/** The text with the company's support contact at its foot, when there is one. */
export function withSupportFooter(text: string, support?: SupportFooter | null): string {
  if (!support) return text;
  return `${text}\n\n--\n${t("core.email.supportFooter", {
    name: support.name,
    email: support.email,
    phone: support.phone,
  })}`;
}

export type SendResult = { sent: true } | { sent: false; reason: "not_configured" | "failed" };

export interface SendOptions {
  /** How long one try may take before it is given up (default 5 seconds). */
  timeoutMs?: number;
  /**
   * Sent to Resend as its Idempotency-Key, the same on both tries, so a first try that did reach
   * Resend is never sent twice. A new random key per call when left out.
   */
  idempotencyKey?: string;
  /** A short fixed word for the failure log, such as "sign_in_code" (never an address). */
  kind?: string;
}

function provider(): "none" | "resend" | "test-outbox" {
  const p = process.env.EMAIL_PROVIDER;
  if (p === "resend" || p === "test-outbox" || p === "none") return p;
  return process.env.RESEND_API_KEY && process.env.EMAIL_FROM ? "resend" : "none";
}

/**
 * The one sender for every HomeDesk email (standard 6.1 §11.6 point 4): sign-in and two-factor
 * codes, links, staff alerts and the Supabase auth emails that come through the send-email hook.
 * No screen or route calls Resend itself.
 *
 * A failed send is tried once more when the failure may pass (no answer, too many requests, or a
 * fault on Resend's side), then logged without the address or the text (§11.6 point 5, §12.6).
 */
export async function sendEmail(
  input: EmailMessage,
  options: SendOptions = {},
): Promise<SendResult> {
  const { support, ...rest } = input;
  const message = { ...rest, text: withSupportFooter(rest.text, support) };
  const p = provider();
  if (p === "test-outbox") {
    try {
      return await testOutbox(message);
    } catch {
      return { sent: false, reason: "failed" };
    }
  }
  if (p !== "resend") return { sent: false, reason: "not_configured" };
  const timeoutMs = options.timeoutMs ?? 5_000;
  const idempotencyKey = (options.idempotencyKey ?? randomUUID()).slice(0, 256);
  let last: Attempt = { ok: false, retry: false, status: null };
  for (let attempt = 1; attempt <= 2; attempt += 1) {
    last = await resend(message, timeoutMs, idempotencyKey);
    if (last.ok) return { sent: true };
    if (last.notConfigured) return { sent: false, reason: "not_configured" };
    if (!last.retry) break;
  }
  logSendFailure(options.kind ?? "email", last.status);
  return { sent: false, reason: "failed" };
}

/**
 * One line for the server log on a failed send: what kind of email and Resend's answer code. Never
 * the address, the subject or the text (they can hold a sign-in code).
 */
function logSendFailure(kind: string, status: number | null) {
  const safeKind = /^[a-z0-9_.-]{1,40}$/.test(kind) ? kind : "email";
  console.error(
    JSON.stringify({ event: "email.send_failed", kind: safeKind, status: status ?? "no_answer" }),
  );
}

export function isEmailConfigured(): boolean {
  const p = provider();
  if (p === "resend") return Boolean(process.env.RESEND_API_KEY && process.env.EMAIL_FROM);
  return p === "test-outbox" && process.env.VERCEL_ENV !== "production";
}

async function testOutbox(message: Omit<EmailMessage, "support">): Promise<SendResult> {
  const dir = process.env.HOMEDESK_TEST_OUTBOX_DIR;
  if (!dir || process.env.VERCEL_ENV === "production")
    return { sent: false, reason: "not_configured" };
  await mkdir(dir, { recursive: true });
  const name = `${message.to.replace(/[^a-z0-9@.]/gi, "_")}.json`;
  await writeFile(path.join(dir, name), JSON.stringify(message));
  return { sent: true };
}

type Attempt = { ok: boolean; retry: boolean; status: number | null; notConfigured?: boolean };

async function resend(
  message: Omit<EmailMessage, "support">,
  timeoutMs: number,
  idempotencyKey: string,
): Promise<Attempt> {
  const key = process.env.RESEND_API_KEY;
  const from = process.env.EMAIL_FROM;
  if (!key || !from) return { ok: false, retry: false, status: null, notConfigured: true };
  try {
    const res = await fetch("https://api.resend.com/emails", {
      method: "POST",
      headers: {
        Authorization: `Bearer ${key}`,
        "Content-Type": "application/json",
        "Idempotency-Key": idempotencyKey,
      },
      body: JSON.stringify({
        from,
        to: [message.to],
        subject: message.subject,
        text: message.text,
      }),
      // A sign-in waits on this; give up rather than hang (the person can ask for a new code).
      signal: AbortSignal.timeout(timeoutMs),
      cache: "no-store",
    });
    if (res.ok) return { ok: true, retry: false, status: res.status };
    return { ok: false, retry: res.status === 429 || res.status >= 500, status: res.status };
  } catch {
    // No answer in time, or the network failed: worth one more try.
    return { ok: false, retry: true, status: null };
  }
}
