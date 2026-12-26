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

const b1 = "11111111-1111-4111-8111-111111111111";
const b2 = "33333333-3333-4333-8333-333333333333";
const other = "55555555-5555-4555-8555-555555555555";
const staff = (permissions: Record<string, string>) => ({
  kind: "staff",
  tenantId: "99999999-9999-4999-8999-999999999999",
  isOwner: false,
  permissions,
});

/** A query builder that records its filters and answers with `rows`. */
function table(rows: unknown[], seen: Array<[string, unknown[]]>) {
  const q: Record<string, unknown> = {};
  for (const m of ["select", "eq", "in", "gte", "lte", "gt", "order"]) {
    q[m] = (...args: unknown[]) => {
      seen.push([m, args]);
      return q;
    };
  }
  q.maybeSingle = async () => ({ data: { time_zone: "Asia/Kolkata" }, error: null });
  let served = false;
  q.limit = async () => {
    seen.push(["limit", []]);
    const data = served ? [] : rows;
    served = true;
    return { data, error: null };
  };
  q.then = (res: (v: unknown) => unknown) => res({ data: rows, error: null });
  return q;
}

describe("loadOverviewCharts (server action)", () => {
  let seen: Array<[string, unknown[]]>;
  beforeEach(() => {
    rpc.mockReset();
    from.mockReset();
    serverKey.mockReset();
    seen = [];
    rpc.mockResolvedValue({ data: { branches: [{ id: b1 }, { id: b2 }] }, error: null });
    from.mockImplementation((name: string) =>
      table(
        name === "payments"
          ? [
              {
                business_date: "2026-12-04",
                payment_mode_id: "m",
                is_cash_like: true,
                signed_amount: 10,
              },
            ]
          : [],
        seen,
      ),
    );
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

  it("refuses a malformed branch and a branch outside the overview", async () => {
    access.current = staff({ "money.view_all_cash": "full" });
    expect(await loadOverviewCharts("not-a-uuid")).toBeNull();
    expect(await loadOverviewCharts(other)).toBeNull();
    expect(seen.some(([m]) => m === "limit")).toBe(false);
  });

  it("reads the overview's branches as the person, never with the server key", async () => {
    access.current = staff({ "money.view_all_cash": "full" });
    const charts = await loadOverviewCharts(null);
    expect(charts?.total).toBeGreaterThanOrEqual(0);
    expect(charts?.tiles?.recorded).toBeGreaterThanOrEqual(0);
    expect(rpc).toHaveBeenCalledWith("money_cash_overview", { p_branch_id: null });
    expect(seen).toContainEqual(["in", ["branch_id", [b1, b2]]]);
    expect(serverKey).not.toHaveBeenCalled();
  });

  it("narrows to the chosen branch", async () => {
    access.current = staff({ "money.view_all_cash": "full" });
    await loadOverviewCharts(b2);
    expect(seen).toContainEqual(["in", ["branch_id", [b2]]]);
  });
});
