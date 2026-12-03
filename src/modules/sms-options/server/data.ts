import "server-only";
import type { SupabaseClient } from "@supabase/supabase-js";
import { smsAvailable } from "@/modules/sms/server/status";
import { linkBaseFrom, smsOptionsView, type SmsOptionsView, type SmsSwitches } from "../model";

// Reads for the SMS options. Both run as the signed-in person (the caller passes the user's database
// connection): staff learn only switches and yes/no answers, never credits or numbers (DL-925).

/** The configured site address for links sent by SMS, or null (then link SMS stay off). */
export const smsLinkBase = (): string | null => linkBaseFrom(process.env.NEXT_PUBLIC_SITE_URL);

/** Which SMS options a staff screen may offer right now. */
export async function loadSmsOptions(db: SupabaseClient): Promise<SmsOptionsView> {
  const [switches, available] = await Promise.all([db.rpc("sms_options"), smsAvailable(db)]);
  const s =
    switches.error || !switches.data || typeof switches.data !== "object"
      ? null
      : (switches.data as Record<string, unknown>);
  return smsOptionsView(s, available.events, smsLinkBase());
}

/** The Owner's switches (the SMS page). Null when the reader may not see them. */
export async function loadSmsSwitches(
  db: SupabaseClient,
  tenantId: string,
): Promise<SmsSwitches | null> {
  const r = await db
    .from("sms_settings")
    .select("is_rating_link_by_sms, is_tracking_link_by_sms, is_mobile_change_otp")
    .eq("tenant_id", tenantId)
    .maybeSingle();
  const row = r.data as Record<string, unknown> | null;
  if (!row) return null;
  return {
    ratingLinkBySms: row.is_rating_link_by_sms === true,
    trackingLinkBySms: row.is_tracking_link_by_sms === true,
    mobileChangeCode: row.is_mobile_change_otp === true,
  };
}
