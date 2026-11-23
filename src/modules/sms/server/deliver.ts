import "server-only";
import { serverKeyClient } from "@/core/auth/supabase";
import { sendThroughGateway, type GatewayResult } from "./gateway";

/**
 * What a step's database door returns after it queued an SMS (app.sms_queue or app.sms_otp_start):
 * the message id and the real text to send. A repeated request returns only the id: it was sent
 * (or tried) the first time, so nothing is sent again.
 */
export interface QueuedSms {
  sms_log_id: string;
  repeat: boolean;
  to?: string;
  text?: string;
  dlt_template_id?: string;
}

/** The door's answer without the number, the real text (it may hold a code) and the DLT id. */
export type SafeAnswer<T> = Omit<T, "to" | "text" | "dlt_template_id">;

/**
 * Sends a queued SMS and records the gateway's answer (public.sms_record_result, server key only).
 * A message that is not sent gets its credits back in the database. Returns whether it was sent.
 * Never logs the text (it may hold a one-time code). If recording the answer fails, it is tried once
 * more; a message still left "queued" is swept by the database after 15 minutes (its credits come
 * back, app.sms_sweep_stuck).
 */
export async function deliverQueuedSms(queued: QueuedSms): Promise<GatewayResult | null> {
  if (queued.repeat || !queued.to || !queued.text || !queued.dlt_template_id) return null;
  const result = await sendThroughGateway({
    to: queued.to,
    text: queued.text,
    dltTemplateId: queued.dlt_template_id,
  });
  const record = () =>
    serverKeyClient().rpc("sms_record_result", {
      p_sms_log_id: queued.sms_log_id,
      p_sent: result.sent,
      p_provider: result.provider,
      p_provider_message_id: result.sent ? result.messageId : null,
      p_failure_code: result.sent ? null : result.reason,
    });
  const first = await record();
  if (first?.error) await record();
  return result;
}

/**
 * The one way a step's server action should send the SMS its door queued (review S7 of PR 57): sends
 * it, then hands back a copy of the door's answer WITHOUT the number, the text and the DLT id, so the
 * code can never reach a browser. Pass the copy, never the door's own answer, to the screen.
 */
export async function deliverAndStrip<T extends QueuedSms>(
  answer: T,
): Promise<{ sms: GatewayResult | null; answer: SafeAnswer<T> }> {
  const sms = await deliverQueuedSms(answer);
  const safe: Record<string, unknown> = { ...(answer as Record<string, unknown>) };
  delete safe.to;
  delete safe.text;
  delete safe.dlt_template_id;
  return { sms, answer: safe as SafeAnswer<T> };
}
