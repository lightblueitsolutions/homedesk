import "server-only";
import { mkdir, writeFile } from "node:fs/promises";
import path from "node:path";
import { t } from "@/core/i18n";

/**
 * Sends HomeDesk's few transactional emails (sign-in codes). Behind one interface so the provider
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

function provider(): "none" | "resend" | "test-outbox" {
  const p = process.env.EMAIL_PROVIDER;
  if (p === "resend" || p === "test-outbox" || p === "none") return p;
  return process.env.RESEND_API_KEY && process.env.EMAIL_FROM ? "resend" : "none";
}

export async function sendEmail(input: EmailMessage): Promise<SendResult> {
  const { support, ...rest } = input;
  const message = { ...rest, text: withSupportFooter(rest.text, support) };
  const p = provider();
  try {
    if (p === "test-outbox") return await testOutbox(message);
    if (p === "resend") return await resend(message);
    return { sent: false, reason: "not_configured" };
  } catch {
    // Never log the message: it holds a sign-in code.
    return { sent: false, reason: "failed" };
  }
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

async function resend(message: Omit<EmailMessage, "support">): Promise<SendResult> {
  const key = process.env.RESEND_API_KEY;
  const from = process.env.EMAIL_FROM;
  if (!key || !from) return { sent: false, reason: "not_configured" };
  const res = await fetch("https://api.resend.com/emails", {
    method: "POST",
    headers: { Authorization: `Bearer ${key}`, "Content-Type": "application/json" },
    body: JSON.stringify({ from, to: [message.to], subject: message.subject, text: message.text }),
    // A sign-in waits on this; give up rather than hang (the person can ask for a new code).
    signal: AbortSignal.timeout(10_000),
    cache: "no-store",
  });
  return res.ok ? { sent: true } : { sent: false, reason: "failed" };
}
