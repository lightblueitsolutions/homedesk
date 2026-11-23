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

/**
 * Sends a queued SMS and records the gateway's answer (public.sms_record_result, server key only).
 * A message that is not sent gets its credits back in the database. Returns whether it was sent.
 * Never logs the text (it may hold a one-time code).
 */
export async function deliverQueuedSms(queued: QueuedSms): Promise<GatewayResult | null> {
  if (queued.repeat || !queued.to || !queued.text || !queued.dlt_template_id) return null;
  const result = await sendThroughGateway({
    to: queued.to,
    text: queued.text,
    dltTemplateId: queued.dlt_template_id,
  });
  await serverKeyClient().rpc("sms_record_result", {
    p_sms_log_id: queued.sms_log_id,
    p_sent: result.sent,
    p_provider: result.provider,
    p_provider_message_id: result.sent ? result.messageId : null,
    p_failure_code: result.sent ? null : result.reason,
  });
  return result;
}
