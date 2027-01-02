import { describe, expect, it, vi } from "vitest";
import type { SupabaseClient } from "@supabase/supabase-js";
import { StoreError } from "./actions";
import { supabasePaymentModesStore } from "./supabase-store";

const TENANT = "d1000000-0000-4000-8000-000000000000";
const KEY = "44444444-4444-4444-8444-444444444444";

function fakeClient(result: { data?: unknown; error?: { code: string; message: string } | null }) {
  const calls: Record<string, unknown[]> = {};
  const chain: Record<string, unknown> = {};
  for (const m of ["select", "order", "eq", "insert", "update"]) {
    chain[m] = vi.fn((...args: unknown[]) => {
      calls[m] = args;
      return chain;
    });
  }
  chain.then = (resolve: (v: unknown) => void) => resolve({ data: null, error: null, ...result });
  const client = {
    from: vi.fn(() => chain),
    rpc: vi.fn(async (_name: string, args: Record<string, unknown>) => {
      calls.rpc = [args];
      return {
        data: result.data === undefined ? { id: "m1" } : result.data,
        error: result.error ?? null,
      };
    }),
  };
  return { client: client as unknown as SupabaseClient, calls, raw: client };
}

describe("payment modes database store", () => {
  it("adds a mode to the signed-in person's own company", async () => {
    const f = fakeClient({});
    await supabasePaymentModesStore(f.client, TENANT, KEY).insert({
      name: "Cheque",
      isCashLike: true,
    });
    // Through the keyed door with the screen's one-time key (standard 1.3).
    expect(f.raw.rpc).toHaveBeenCalledWith("keyed_write", {
      p_table: "payment_modes",
      p_op: "insert",
      p_id: null,
      p_row: { tenant_id: TENANT, name: "Cheque", is_cash_like: true },
      p_request_key: KEY,
    });
    expect(f.raw.from).not.toHaveBeenCalled();
  });

  it("lists the modes in the company's own order, and never an empty list for a refusal", async () => {
    const row = {
      id: "m1",
      name: "Cash",
      base_key: "cash",
      is_built_in: true,
      is_cash_like: true,
      is_active: true,
      is_locked: false,
      is_used: false,
      sort_order: 10,
    };
    const f = fakeClient({ data: [row] });
    const list = await supabasePaymentModesStore(f.client, TENANT).list();
    expect(list).toMatchObject([{ id: "m1", name: "Cash", isCashLike: true, sortOrder: 10 }]);
    const no = fakeClient({ error: { code: "42501", message: "refused" } });
    await expect(supabasePaymentModesStore(no.client, TENANT).list()).rejects.toMatchObject({
      code: "42501",
    });
  });

  it("treats a change that touched no row as refused", async () => {
    const f = fakeClient({ data: null });
    await expect(
      supabasePaymentModesStore(f.client, TENANT).update("x", { isActive: false }),
    ).rejects.toMatchObject({ code: "42501" });
  });

  it("passes the database's refusal code on", async () => {
    const f = fakeClient({ error: { code: "23505", message: "duplicate" } });
    const err = await supabasePaymentModesStore(f.client, TENANT)
      .insert({ name: "Cash", isCashLike: false })
      .catch((e: unknown) => e);
    expect(err).toBeInstanceOf(StoreError);
    expect((err as StoreError).code).toBe("23505");
  });

  it("deletes only through the function that records the reason", async () => {
    const f = fakeClient({});
    await supabasePaymentModesStore(f.client, TENANT).remove("id-1", "Added by mistake");
    expect(f.raw.rpc).toHaveBeenCalledWith("keyed_rpc", {
      p_fn: "delete_payment_mode",
      p_args: { p_id: "id-1", p_reason: "Added by mistake" },
      p_request_key: null,
    });
    expect(f.raw.from).not.toHaveBeenCalled();
  });
});
