import "server-only";
import type { SupabaseClient } from "@supabase/supabase-js";
import type { CreditEntry, SmsCredits, SmsMessage, SmsTemplate } from "../model";

// Reads for the SMS screens. Every one runs as the signed-in person (the caller passes the user's
// database connection), so row level security decides what comes back: a company's balance, ledger
// and messages for its Owner and the super admin; the registered texts for the super admin only.

type Row = Record<string, unknown>;
const rows = (r: { data: unknown }): Row[] => (Array.isArray(r.data) ? (r.data as Row[]) : []);

/** A company's credits and its newest 50 ledger entries. Null when the reader may not see them. */
export async function loadCredits(
  db: SupabaseClient,
  tenantId: string,
): Promise<SmsCredits | null> {
  const [s, e] = await Promise.all([
    db
      .from("sms_settings")
      .select("balance_credits, last_top_up_credits, low_alert_sent_at")
      .eq("tenant_id", tenantId)
      .maybeSingle(),
    db
      .from("sms_credit_entries")
      .select("id, entry_kind, signed_credits, note, created_at")
      .eq("tenant_id", tenantId)
      .order("created_at", { ascending: false })
      .limit(50),
  ]);
  const set = s.data as Row | null;
  if (!set) return null;
  return {
    balance: Number(set.balance_credits),
    lastTopUp: Number(set.last_top_up_credits),
    lowAlertSentAt: (set.low_alert_sent_at as string | null) ?? null,
    entries: rows(e).map((r): CreditEntry => ({
      id: String(r.id),
      kind: r.entry_kind as CreditEntry["kind"],
      signedCredits: Number(r.signed_credits),
      note: (r.note as string | null) ?? null,
      createdAt: String(r.created_at),
    })),
  };
}

/** Every company's balance (the super admin's company list). */
export async function loadAllBalances(
  db: SupabaseClient,
): Promise<Map<string, { balance: number; lastTopUp: number }>> {
  const r = await db.from("sms_settings").select("tenant_id, balance_credits, last_top_up_credits");
  return new Map(
    rows(r).map((x) => [
      String(x.tenant_id),
      { balance: Number(x.balance_credits), lastTopUp: Number(x.last_top_up_credits) },
    ]),
  );
}

/** The newest 50 messages of a company. */
export async function loadMessages(db: SupabaseClient, tenantId: string): Promise<SmsMessage[]> {
  const r = await db
    .from("sms_log")
    .select("id, event_key, to_mobile, body_shown, credits, status, created_at")
    .eq("tenant_id", tenantId)
    .order("created_at", { ascending: false })
    .limit(50);
  return rows(r).map((x) => ({
    id: String(x.id),
    event: String(x.event_key),
    toMobile: x.to_mobile === null ? null : String(x.to_mobile),
    bodyShown: String(x.body_shown),
    credits: Number(x.credits),
    status: x.status as SmsMessage["status"],
    createdAt: String(x.created_at),
  }));
}

/** Every registered text, newest first. */
export async function loadTemplates(db: SupabaseClient): Promise<SmsTemplate[]> {
  const r = await db
    .from("sms_templates")
    .select("id, event_key, language, dlt_template_id, body, is_active, created_at")
    .order("created_at", { ascending: false })
    .limit(500);
  return rows(r).map((x) => ({
    id: String(x.id),
    event: x.event_key as SmsTemplate["event"],
    language: x.language as SmsTemplate["language"],
    dltId: String(x.dlt_template_id),
    body: String(x.body),
    isActive: Boolean(x.is_active),
    createdAt: String(x.created_at),
  }));
}
