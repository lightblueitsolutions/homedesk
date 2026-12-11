import "server-only";
import { mkdir, writeFile } from "node:fs/promises";
import path from "node:path";

/**
 * Sends one SMS through the gateway (Phase 3 section 3.1: an Indian DLT-compliant gateway, Tier B
 * choice, assumption 03-1). Behind one interface so the provider can change: nothing is sent until a
 * provider is configured. Setup steps: docs/sms-setup.md.
 *
 *   SMS_PROVIDER unset       -> MSG91 when MSG91_AUTH_KEY and SMS_SENDER_ID are both set, otherwise
 *                               "none": nothing is sent and the message's credits come back
 *   SMS_PROVIDER=msg91       -> MSG91's HTTP API with MSG91_AUTH_KEY, SMS_SENDER_ID (the 6-letter
 *                               DLT header) and each text's DLT template id
 *   SMS_PROVIDER=none        -> never send (switch off without removing the key)
 *   SMS_PROVIDER=test-outbox -> writes each message to HOMEDESK_TEST_OUTBOX_DIR (tests only, refused
 *                               on a production deployment)
 *
 * The text may hold a one-time code: it is never logged, here or by the caller.
 */
export interface SmsToSend {
  /** A +country number, e.g. +919876543210 (the gateway sends the digits only). */
  to: string;
  text: string;
  dltTemplateId: string;
}

export type GatewayResult =
  | { sent: true; provider: string; messageId: string | null }
  | {
      sent: false;
      provider: string;
      reason: "provider_not_configured" | "gateway_refused" | "gateway_unreachable";
    };

type Provider = "none" | "msg91" | "test-outbox";

export function smsProvider(): Provider {
  const p = process.env.SMS_PROVIDER;
  if (p === "msg91" || p === "test-outbox" || p === "none") return p;
  return process.env.MSG91_AUTH_KEY && process.env.SMS_SENDER_ID ? "msg91" : "none";
}

export function isSmsConfigured(): boolean {
  const p = smsProvider();
  if (p === "msg91") return Boolean(process.env.MSG91_AUTH_KEY && process.env.SMS_SENDER_ID);
  return p === "test-outbox" && process.env.VERCEL_ENV !== "production";
}

export async function sendThroughGateway(sms: SmsToSend): Promise<GatewayResult> {
  const p = smsProvider();
  try {
    if (p === "test-outbox") return await testOutbox(sms);
    if (p === "msg91") return await msg91(sms);
    return { sent: false, provider: "none", reason: "provider_not_configured" };
  } catch {
    return { sent: false, provider: p, reason: "gateway_unreachable" };
  }
}

async function testOutbox(sms: SmsToSend): Promise<GatewayResult> {
  const dir = process.env.HOMEDESK_TEST_OUTBOX_DIR;
  if (!dir || process.env.VERCEL_ENV === "production")
    return { sent: false, provider: "test-outbox", reason: "provider_not_configured" };
  await mkdir(dir, { recursive: true });
  await writeFile(path.join(dir, `sms-${sms.to.replace(/[^0-9]/g, "")}.json`), JSON.stringify(sms));
  return { sent: true, provider: "test-outbox", messageId: null };
}

async function msg91(sms: SmsToSend): Promise<GatewayResult> {
  const key = process.env.MSG91_AUTH_KEY;
  const sender = process.env.SMS_SENDER_ID;
  if (!key || !sender) return { sent: false, provider: "msg91", reason: "provider_not_configured" };
  const res = await fetch("https://api.msg91.com/api/v2/sendsms", {
    method: "POST",
    headers: { authkey: key, "Content-Type": "application/json" },
    body: JSON.stringify({
      sender,
      route: "4",
      country: "0",
      DLT_TE_ID: sms.dltTemplateId,
      // Numbers are stored as +country number (DL-2644); MSG91 wants the digits only (country "0").
      sms: [{ message: sms.text, to: [sms.to.replace(/\D/g, "")] }],
    }),
    // A person may be waiting for a code: give up rather than hang (they can ask again).
    signal: AbortSignal.timeout(10_000),
    cache: "no-store",
  });
  if (!res.ok) return { sent: false, provider: "msg91", reason: "gateway_refused" };
  const body = (await res.json().catch(() => null)) as { type?: string; message?: string } | null;
  if (body?.type !== "success")
    return { sent: false, provider: "msg91", reason: "gateway_refused" };
  return {
    sent: true,
    provider: "msg91",
    messageId: typeof body.message === "string" ? body.message.slice(0, 200) : null,
  };
}
