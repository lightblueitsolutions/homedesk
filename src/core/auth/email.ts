import "server-only";
import { mkdir, writeFile } from "node:fs/promises";
import path from "node:path";

/**
 * Sends HomeDesk's few transactional emails (sign-in codes). Behind one interface so the provider
 * can be chosen later (assumption 01-23): nothing real is sent until a provider is configured.
 *
 *   EMAIL_PROVIDER unset       -> "none": codes cannot be sent; email-code sign-in reports that
 *   EMAIL_PROVIDER=test-outbox -> writes each message to HOMEDESK_TEST_OUTBOX_DIR (tests only,
 *                                 refused on a production deployment)
 *   EMAIL_PROVIDER=resend      -> Resend's HTTP API with RESEND_API_KEY and EMAIL_FROM (ready,
 *                                 not switched on; needs Ibrahim's choice of provider)
 */
export interface EmailMessage {
  to: string;
  subject: string;
  text: string;
}

export type SendResult = { sent: true } | { sent: false; reason: "not_configured" | "failed" };

export async function sendEmail(message: EmailMessage): Promise<SendResult> {
  const provider = process.env.EMAIL_PROVIDER ?? "none";
  try {
    if (provider === "test-outbox") return await testOutbox(message);
    if (provider === "resend") return await resend(message);
    return { sent: false, reason: "not_configured" };
  } catch {
    // Never log the message: it holds a sign-in code.
    return { sent: false, reason: "failed" };
  }
}

export function isEmailConfigured(): boolean {
  const p = process.env.EMAIL_PROVIDER;
  return p === "resend" || (p === "test-outbox" && process.env.VERCEL_ENV !== "production");
}

async function testOutbox(message: EmailMessage): Promise<SendResult> {
  const dir = process.env.HOMEDESK_TEST_OUTBOX_DIR;
  if (!dir || process.env.VERCEL_ENV === "production")
    return { sent: false, reason: "not_configured" };
  await mkdir(dir, { recursive: true });
  const name = `${message.to.replace(/[^a-z0-9@.]/gi, "_")}.json`;
  await writeFile(path.join(dir, name), JSON.stringify(message));
  return { sent: true };
}

async function resend(message: EmailMessage): Promise<SendResult> {
  const key = process.env.RESEND_API_KEY;
  const from = process.env.EMAIL_FROM;
  if (!key || !from) return { sent: false, reason: "not_configured" };
  const res = await fetch("https://api.resend.com/emails", {
    method: "POST",
    headers: { Authorization: `Bearer ${key}`, "Content-Type": "application/json" },
    body: JSON.stringify({ from, to: [message.to], subject: message.subject, text: message.text }),
  });
  return res.ok ? { sent: true } : { sent: false, reason: "failed" };
}
