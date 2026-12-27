import type { SupabaseClient } from "@supabase/supabase-js";
import type { MoneyBranch, PanelMode } from "../model";
import { dayIn } from "@/core/regional/days";

export interface MoneySettings {
  currency: string;
  timeZone: string;
  /** The company's own word for customers, plural (e.g. "Patients"). */
  customerPlural?: string;
  /** The same word, singular (e.g. "Patient"). */
  customerSingular?: string;
}

/** The company's currency and time zone, read as the signed-in person. */
export async function loadMoneySettings(
  db: SupabaseClient,
  tenantId: string,
): Promise<MoneySettings> {
  const { data } = await db
    .from("tenant_settings")
    .select("currency_code, time_zone, customer_label_plural, customer_label_singular")
    .eq("tenant_id", tenantId)
    .maybeSingle();
  const s = (data ?? {}) as {
    currency_code?: string;
    time_zone?: string;
    customer_label_plural?: string;
    customer_label_singular?: string;
  };
  return {
    currency: s.currency_code ?? "INR",
    timeZone: s.time_zone ?? "Asia/Kolkata",
    customerPlural: s.customer_label_plural ?? "Customers",
    customerSingular: s.customer_label_singular ?? "Customer",
  };
}

/** Branches where the person may receive cash, close the day, or see all cash. */
export async function loadMoneyBranches(db: SupabaseClient): Promise<MoneyBranch[]> {
  const { data, error } = await db.rpc("money_my_branches");
  return error || !Array.isArray(data) ? [] : (data as MoneyBranch[]);
}

/** The company's payment modes in use, in their order. */
export async function loadPaymentModes(db: SupabaseClient, tenantId: string): Promise<PanelMode[]> {
  const { data } = await db
    .from("payment_modes")
    .select("id, name, is_cash_like, base_key")
    .eq("tenant_id", tenantId)
    .eq("is_active", true)
    .eq("is_locked", false)
    .order("sort_order")
    .order("name");
  return (data as PanelMode[] | null) ?? [];
}

/** The money rules on the page Settings, Orders: when the "day not closed" alert goes out, company
 * time (DL-5726), and whether bill photos are compared with the amount (DL-5741). */
export async function loadOrderMoneyRules(
  db: SupabaseClient,
  tenantId: string,
): Promise<{ closeAlertAt: string; isPhotoCheckOn: boolean }> {
  const { data, error } = await db
    .from("tenant_settings")
    .select("day_close_alert_at, is_bill_photo_check_on")
    .eq("tenant_id", tenantId)
    .maybeSingle();
  // Never the standard rules in place of the company's own: the page would offer to save them.
  if (error) throw error;
  const s = (data ?? {}) as { day_close_alert_at?: string; is_bill_photo_check_on?: boolean };
  return {
    closeAlertAt: s.day_close_alert_at ?? "07:00:00",
    isPhotoCheckOn: s.is_bill_photo_check_on ?? false,
  };
}

/** Today in the company's time zone, as YYYY-MM-DD. */
export const todayIn = (timeZone: string, now = new Date()): string => dayIn(timeZone, now);
