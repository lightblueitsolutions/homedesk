import { beforeEach, describe, expect, it, vi } from "vitest";

// The money overview pictures' server action (DL-2160): who may ask, which branches it reads,
// and that every read runs as the signed-in person (never the server key).
const access = vi.hoisted(() => ({ current: null as unknown }));
const rpc = vi.fn();
const from = vi.fn();
const serverKey = vi.fn();
vi.mock("next/headers", () => ({ headers: async () => new Headers() }));
vi.mock("@/core/auth/access", () => ({
  getAccess: async () => access.current,
  can: (a: { isOwner?: boolean; permissions?: Record<string, string> } | null, key: string) =>
    Boolean(a && (a.isOwner || (a.permissions && key in a.permissions))),
}));
vi.mock("@/core/auth/request", () => ({ visitorIp: () => null }));
vi.mock("@/core/auth/sign-in", () => ({
  currentSessionId: async () => "22222222-2222-4222-8222-222222222222",
}));
vi.mock("@/core/auth/supabase", () => ({
  userClient: async () => ({ rpc, from }),
  serverKeyClient: () => serverKey(),
}));

const { loadOverviewCharts } = await import("./actions");

const b2 = "33333333-3333-4333-8333-333333333333";
const other = "55555555-5555-4555-8555-555555555555";
const staff = (permissions: Record<string, string>) => ({
  kind: "staff",
  tenantId: "99999999-9999-4999-8999-999999999999",
  isOwner: false,
  permissions,
});

const figures = {
  today: "2026-12-04",
  month: {
    days: [{ business_date: "2026-12-04", received: 10, tips: 0, delivery: 10, advance: 0 }],
    delivery_orders: 1,
    advance_orders: 0,
    paid_orders: 1,
  },
  rows: [
    {
      business_date: "2026-12-04",
      payment_mode_id: "m",
      is_cash_like: true,
      money_in: 10,
      tip_amount: 0,
    },
  ],
};

describe("loadOverviewCharts (server action)", () => {
  beforeEach(() => {
    rpc.mockReset();
    from.mockReset();
    serverKey.mockReset();
    rpc.mockResolvedValue({ data: figures, error: null });
    from.mockReturnValue({ select: async () => ({ data: [], error: null }) });
  });

  it("refuses anyone without View all cash, before any read", async () => {
    access.current = staff({ "money.receive_handover": "full" });
    expect(await loadOverviewCharts(null)).toBeNull();
    expect(rpc).not.toHaveBeenCalled();
    expect(from).not.toHaveBeenCalled();
  });

  it("refuses when nobody is signed in", async () => {
    access.current = null;
    expect(await loadOverviewCharts(null)).toBeNull();
    expect(from).not.toHaveBeenCalled();
  });

  it("refuses a malformed branch before any read, and shows nothing for a branch the database refuses", async () => {
    access.current = staff({ "money.view_all_cash": "full" });
    expect(await loadOverviewCharts("not-a-uuid")).toBeNull();
    expect(rpc).not.toHaveBeenCalled();
    // Whose branches these are is decided in the database: 99_m5_figures.test.sql.
    rpc.mockResolvedValue({ data: null, error: null });
    expect(await loadOverviewCharts(other)).toBeNull();
  });

  it("reads the shared figures as the person, never with the server key", async () => {
    access.current = staff({ "money.view_all_cash": "full" });
    const charts = await loadOverviewCharts(null);
    expect(charts?.total).toBe(10);
    expect(charts?.tiles?.recorded).toBe(10);
    expect(rpc).toHaveBeenCalledWith("money_overview_days", { p_branch_id: null });
    expect(serverKey).not.toHaveBeenCalled();
  });

  it("narrows to the chosen branch", async () => {
    access.current = staff({ "money.view_all_cash": "full" });
    await loadOverviewCharts(b2);
    expect(rpc).toHaveBeenCalledWith("money_overview_days", { p_branch_id: b2 });
  });
});
