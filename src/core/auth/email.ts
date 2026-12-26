import "server-only";
import { mkdir, writeFile } from "node:fs/promises";
import path from "node:path";
import { t } from "@/core/i18n";

/**
 * Sends every HomeDesk email (codes, links, alerts, Supabase auth emails). Behind one interface so the provider
 * can change without touching a screen: nothing real is sent until it is configured.
 *
 * Provider: Zoho CPaaS, India (Ibrahim, DL-6500). Setup steps: docs/email-setup.md.
 *
 *   EMAIL_PROVIDER unset       -> Zoho CPaaS when ZOHO_CPAAS_API_KEY and EMAIL_FROM are both set,
 *                                 otherwise "none": nothing is sent and code sign-in reports it
 *   EMAIL_PROVIDER=zoho-cpaas  -> the same, said outright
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

export type SendResult =
  | { sent: true }
  /** `mayRetry`: every try was refused for now (too many requests, closed for a moment); it may go later. */
  | { sent: false; reason: "not_configured" | "failed"; mayRetry?: boolean };

export interface SendOptions {
  /** How long one try may take before it is given up (default 5 seconds). */
  timeoutMs?: number;
  /**
   * A reference for this email, shown beside it in Zoho's logs. Never an address or a code. It does
   * not stop a second copy: Zoho CPaaS has no one-time key (DL-6501).
   */
  reference?: string;
  /**
   * Never risk a second copy: stop at the first try that may have arrived (no answer, or a fault that
   * does not say). For alerts, which the bell has anyway; a sign-in code keeps its second try.
   */
  oneCopy?: boolean;
  /** A short fixed word for the failure log, such as "sign_in_code" (never an address). */
  kind?: string;
}

/** Zoho CPaaS's India data centre: the account, its key and its logs live there. */
const ZOHO_CPAAS_EMAIL_URL = "https://cpaas.zoho.in/v1.1/email";

interface ZohoSettings {
  key: string;
  /** Null when EMAIL_FROM is there but cannot be read as an address: every send then fails. */
  from: Sender | null;
}

interface Sender {
  address: string;
  name?: string;
}

/**
 * The two settings, ready for Zoho; null while either is missing. A sender that is there but
 * unreadable does not count as missing: "not set up" lets people whose second step is an email code
 * in without it (DL-3125), and a typing mistake must never do that. The key may be pasted
 * with or without the "Zoho-enczapikey" word that Zoho's own samples put before it.
 */
function zohoSettings(): ZohoSettings | null {
  const key = (process.env.ZOHO_CPAAS_API_KEY ?? "").trim().replace(/^Zoho-enczapikey\s+/i, "");
  const from = (process.env.EMAIL_FROM ?? "").trim();
  return key && from ? { key, from: parseSender(from) } : null;
}

/** "Name <address>" or a bare address, as Zoho wants it: the two apart. */
function parseSender(raw: string): Sender | null {
  const named = /^(.*)<([^<>]+)>$/.exec(raw);
  const address = (named ? named[2]! : raw).trim();
  if (!/^[^\s@<>]+@[^\s@<>]+\.[^\s@<>]+$/.test(address)) return null;
  const name = named?.[1]!.trim().replace(/^"(.*)"$/, "$1");
  return name ? { address, name } : { address };
}

function provider(): "none" | "zoho-cpaas" | "test-outbox" {
  const p = process.env.EMAIL_PROVIDER;
  if (p === "test-outbox" || p === "none") return p;
  return zohoSettings() ? "zoho-cpaas" : "none";
}

/**
 * The one sender for every HomeDesk email (standard 6.1 §11.6 point 4): sign-in and two-factor
 * codes, links, staff alerts and the Supabase auth emails that come through the send-email hook.
 * No screen or route calls Zoho itself.
 *
 * A failed send is tried once more when the failure may pass (no answer, too many requests, or a
 * fault on Zoho's side), then logged without the address or the text (§11.6 point 5, §12.6).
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
  const settings = p === "zoho-cpaas" ? zohoSettings() : null;
  if (!settings) return { sent: false, reason: "not_configured" };
  const { key, from } = settings;
  if (!from) {
    logSendFailure(options.kind ?? "email", { status: "bad_sender", code: null });
    return { sent: false, reason: "failed" };
  }
  const timeoutMs = options.timeoutMs ?? 5_000;
  let last: Attempt = { ok: false, retry: false, status: null, code: null };
  let refusedForNow = true;
  for (let attempt = 1; attempt <= 2; attempt += 1) {
    last = await zohoSend({ key, from }, message, timeoutMs, options.reference);
    if (last.ok) return { sent: true };
    refusedForNow &&= last.status === 429 || last.status === 503;
    if (!last.retry || (options.oneCopy && !refusedForNow)) break;
  }
  logSendFailure(options.kind ?? "email", last);
  // Only when no try can have arrived: Zoho cannot tell a second copy from the first.
  return refusedForNow
    ? { sent: false, reason: "failed", mayRetry: true }
    : { sent: false, reason: "failed" };
}

/**
 * One line for the server log on a failed send: what kind of email and Zoho's answer codes.
 * Never the address, the subject or the text (they can hold a sign-in code).
 */
function logSendFailure(
  kind: string,
  last: { status: number | "bad_sender" | null; code: string | null },
) {
  const safeKind = /^[a-z0-9_.-]{1,40}$/.test(kind) ? kind : "email";
  console.error(
    JSON.stringify({
      event: "email.send_failed",
      kind: safeKind,
      status: last.status ?? "no_answer",
      ...(last.code ? { code: last.code } : {}),
    }),
  );
}

export function isEmailConfigured(): boolean {
  const p = provider();
  if (p === "zoho-cpaas") return true;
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

type Attempt = { ok: boolean; retry: boolean; status: number | null; code: string | null };

async function zohoSend(
  { key, from }: { key: string; from: Sender },
  message: Omit<EmailMessage, "support">,
  timeoutMs: number,
  reference: string | undefined,
): Promise<Attempt> {
  try {
    const res = await fetch(ZOHO_CPAAS_EMAIL_URL, {
      method: "POST",
      headers: {
        Accept: "application/json",
        Authorization: `Zoho-enczapikey ${key}`,
        "Content-Type": "application/json",
      },
      body: JSON.stringify({
        from,
        to: [{ email_address: { address: message.to } }],
        subject: message.subject,
        textbody: message.text,
        // No tracking: it would rewrite sign-in and location links to pass through Zoho first.
        track_clicks: false,
        track_opens: false,
        ...(reference ? { client_reference: reference.slice(0, 200) } : {}),
      }),
      // A sign-in waits on this; give up rather than hang (the person can ask for a new code).
      signal: AbortSignal.timeout(timeoutMs),
      cache: "no-store",
    });
    if (res.ok) return { ok: true, retry: false, status: res.status, code: null };
    return {
      ok: false,
      retry: res.status === 429 || res.status >= 500,
      status: res.status,
      code: await zohoErrorCode(res),
    };
  } catch {
    // No answer in time, or the network failed: worth one more try.
    return { ok: false, retry: true, status: null, code: null };
  }
}

/**
 * Zoho's own error codes from a refused send, such as "TM_4001/SM_111" (sender domain not
 * verified). Only the codes: the rest of the answer can repeat an address.
 */
async function zohoErrorCode(res: Response): Promise<string | null> {
  const body = await res.text().catch(() => "");
  const found = body.match(/"(?:TM|SM|GE|UE|MTR|LE|SMI|SERR|AE)_\d{3,4}"/g) ?? [];
  return [...new Set(found)].slice(0, 3).join("/").replaceAll('"', "") || null;
}
