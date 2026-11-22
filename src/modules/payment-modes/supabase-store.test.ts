import { describe, expect, it, vi } from "vitest";
import type { SupabaseClient } from "@supabase/supabase-js";
import { StoreError } from "./actions";
import { supabasePaymentModesStore } from "./supabase-store";

const TENANT = "d1000000-0000-4000-8000-000000000000";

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
    rpc: vi.fn(async () => ({ error: result.error ?? null })),
  };
  return { client: client as unknown as SupabaseClient, calls, raw: client };
}

describe("payment modes database store", () => {
  it("adds a mode to the signed-in person's own company", async () => {
    const f = fakeClient({});
    await supabasePaymentModesStore(f.client, TENANT).insert({ name: "Cheque", isCashLike: true });
    expect(f.calls.insert).toEqual([{ tenant_id: TENANT, name: "Cheque", is_cash_like: true }]);
  });

  it("treats a change that touched no row as refused", async () => {
    const f = fakeClient({ data: [] });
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
    expect(f.raw.rpc).toHaveBeenCalledWith("delete_payment_mode", {
      p_id: "id-1",
      p_reason: "Added by mistake",
    });
    expect(f.raw.from).not.toHaveBeenCalled();
  });
});
