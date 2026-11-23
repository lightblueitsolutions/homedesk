import "server-only";
import type { SupabaseClient } from "@supabase/supabase-js";
import { isSmsConfigured } from "./gateway";

/** What a staff screen may know about SMS: yes or no, overall and per kind. Never the numbers. */
export interface SmsAvailability {
  hasCredits: boolean;
  events: Record<string, boolean>;
}

/**
 * Can SMS be sent now, for the signed-in staff member's company (review S6 of PR 57)? Combines the
 * database's answer (country served, credits, registered texts: public.sms_status) with whether the
 * gateway is set up on the server. Until the gateway keys are set, every answer is "no", so a screen
 * falls back (points: branch manager approval) instead of waiting for a code that never comes.
 */
export async function smsAvailable(db: SupabaseClient): Promise<SmsAvailability> {
  const none: SmsAvailability = { hasCredits: false, events: {} };
  if (!isSmsConfigured()) return none;
  const { data, error } = await db.rpc("sms_status");
  if (error || !data || typeof data !== "object") return none;
  const d = data as { has_credits?: unknown; events?: Record<string, unknown> };
  const events: Record<string, boolean> = {};
  for (const [k, v] of Object.entries(d.events ?? {})) events[k] = v === true;
  return { hasCredits: d.has_credits === true, events };
}
