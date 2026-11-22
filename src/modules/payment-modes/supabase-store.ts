import type { SupabaseClient } from "@supabase/supabase-js";
import { type PaymentModesStore, StoreError } from "./actions";
import { PAYMENT_MODE_COLUMNS, type PaymentModeRow, fromRow } from "./model";

type Failure = { code?: string; message: string } | null;

function check(error: Failure): void {
  if (error) throw new StoreError(error.code ?? "", error.message);
}

/**
 * Payment modes read and written as the signed-in person (never the server key), so row level
 * security and the database guard check every change again.
 */
export function supabasePaymentModesStore(
  client: SupabaseClient,
  /** The signed-in person's company, read from the database on the server (never from the browser). */
  tenantId: string,
): PaymentModesStore {
  return {
    async list() {
      const { data, error } = await client
        .from("payment_modes")
        .select(PAYMENT_MODE_COLUMNS)
        .order("sort_order")
        .order("created_at");
      check(error);
      return ((data ?? []) as PaymentModeRow[]).map(fromRow);
    },
    async insert({ name, isCashLike }) {
      const { error } = await client
        .from("payment_modes")
        .insert({ tenant_id: tenantId, name, is_cash_like: isCashLike });
      check(error);
    },
    async update(id, patch) {
      const row: Record<string, unknown> = {};
      if (patch.name !== undefined) row.name = patch.name;
      if (patch.isCashLike !== undefined) row.is_cash_like = patch.isCashLike;
      if (patch.isActive !== undefined) row.is_active = patch.isActive;
      const { data, error } = await client
        .from("payment_modes")
        .update(row)
        .eq("id", id)
        .select("id");
      check(error);
      // Row level security hides refused rows instead of raising: zero rows means not allowed.
      if (!data || data.length !== 1) throw new StoreError("42501", "No payment mode was changed.");
    },
    async remove(id, reason) {
      const { error } = await client.rpc("delete_payment_mode", { p_id: id, p_reason: reason });
      check(error);
    },
  };
}
