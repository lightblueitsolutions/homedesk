import "server-only";
import type { SupabaseClient } from "@supabase/supabase-js";
import type { Briefing } from "../model";

/** The person's briefing for a morning, or null when they have none or it is not that recent. */
export async function loadBriefing(
  db: SupabaseClient,
  day: string | null,
  /** Only what the card on Today shows. */
  isShort = false,
): Promise<Briefing | null> {
  const { data, error } = await db.rpc("morning_briefing", { p_day: day, p_is_short: isShort });
  if (error) throw error;
  return (data as Briefing | null) ?? null;
}

/** For the card on Today: none when the person has no briefing, or the Owner switched it off. */
export async function loadBriefingCard(db: SupabaseClient): Promise<Briefing | null> {
  const b = await loadBriefing(db, null, true).catch(() => null);
  return b?.is_on ? b : null;
}

export async function loadBriefingSettings(db: SupabaseClient, tenantId: string) {
  const { data, error } = await db
    .from("tenant_settings")
    .select("is_morning_briefing_on, morning_briefing_at")
    .eq("tenant_id", tenantId)
    .maybeSingle();
  // Never the standard values in place of the company's own: the page would offer to save them.
  if (error) throw error;
  const r = data as { is_morning_briefing_on?: boolean; morning_briefing_at?: string } | null;
  return {
    isOn: r?.is_morning_briefing_on ?? true,
    at: (r?.morning_briefing_at ?? "08:00").slice(0, 5),
  };
}
