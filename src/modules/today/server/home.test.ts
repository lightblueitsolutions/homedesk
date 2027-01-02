import { beforeEach, describe, expect, it, vi } from "vitest";
import type { SupabaseClient } from "@supabase/supabase-js";
import type { StaffAccess } from "@/core/auth/access";
import type { TodayBoard } from "../model";
import { loadHomePanels, ownLocations, startHome } from "./home";

let rights: string[];
vi.mock("server-only", () => ({}));
vi.mock("@/core/auth/access", () => ({ can: (_: unknown, key: string) => rights.includes(key) }));
vi.mock("@/modules/announcements/server/data", () => ({
  myAnnouncements: async () => [
    { id: "a1", title: "Closed on Monday", showFrom: "2026-12-26", readAt: null, isShowing: true },
    { id: "a2", title: "Over", showFrom: "2026-12-25", readAt: null, isShowing: false },
  ],
}));

const me = { tenantId: "t1" } as unknown as StaffAccess;
const board = { can: { stages: true }, branches: [{ id: "b1" }] } as unknown as TodayBoard;
const days = (last: string, count = 1) =>
  Array.from({ length: 8 }, (_, i) => ({
    day: new Date(Date.parse(last) - (7 - i) * 86_400_000).toISOString().slice(0, 10),
    count: count + i,
  }));
const job = (id: string, over: Record<string, unknown> = {}) => ({
  id,
  job_number: `HV-${id}`,
  stage_id: "s1",
  is_pending_lead: false,
  is_number_pending: false,
  customer_name: "Someone",
  entered_at: "2026-12-27T03:00:00Z",
  ...over,
});
const answer = (over: Record<string, unknown> = {}) => ({
  auto_cancel_at: "03:00:00",
  country_code: "+91",
  workspaces: [
    {
      id: "w1",
      name: "Repairs",
      stages: [{ id: "s1", name: "New" }],
      jobs: [
        job("1", { is_pending_lead: true, stage_id: null }),
        job("2"),
        job("3", { delay_started_at: "2026-12-01T03:00:00Z", delay_limit_minutes: 30 }),
      ],
    },
  ],
  order_days: days("2026-12-27"),
  cancel_categories: [],
  locations: null,
  setup: null,
  ...over,
});

/** A database that gives Home's one read, today only when it is a refresh. */
function database(full: unknown = answer(), error: unknown = null) {
  const asked: unknown[] = [];
  const db = {
    rpc: async (name: string, args: { p_branch_id: string | null; p_is_refresh: boolean }) => {
      asked.push([name, args.p_branch_id, args.p_is_refresh]);
      const a = full as ReturnType<typeof answer> | null;
      return {
        data: a && args.p_is_refresh ? { ...a, order_days: a.order_days.slice(-1) } : a,
        error,
      };
    },
  } as unknown as SupabaseClient;
  return { db, asked };
}

beforeEach(() => {
  rights = ["jobs.view_queue"];
});

describe("Home's one read, started beside the Today board (DL-5746, DL-5752)", () => {
  it("asks before the Today board has answered, and only once", async () => {
    const { db, asked } = database();
    const started = startHome(db, null);
    await started.answer;
    expect(asked).toEqual([["home_page", null, false]]);
    const panels = await loadHomePanels(db, me, null, board, null, started);
    expect(panels.workspaces).toEqual([{ id: "w1", name: "Repairs", open: 2, delayed: 1 }]);
    expect(panels.leads?.map((l) => [l.job.id, l.workspace_name])).toEqual([["1", "Repairs"]]);
    expect(panels.delayed?.map((d) => [d.id, d.stage_name])).toEqual([["3", "New"]]);
    expect(panels.orders).toEqual(days("2026-12-27"));
    expect(panels.announcements?.map((a) => a.id)).toEqual(["a1"]);
    expect([panels.autoCancelAt, panels.countryCode]).toEqual(["03:00:00", "+91"]);
    expect(asked).toHaveLength(1);
  });

  it("asks again when the page falls back to another choice of location", async () => {
    const { db, asked } = database();
    const started = startHome(db, "b9");
    await loadHomePanels(db, me, null, board, null, started);
    expect(asked).toEqual([
      ["home_page", "b9", false],
      ["home_page", null, false],
    ]);
  });

  it("counts only today again on a live refresh, beside the days the page has", async () => {
    const { db, asked } = database(answer({ order_days: days("2026-12-27", 50) }));
    const known = days("2026-12-27");
    const panels = await loadHomePanels(db, me, "b1", board, known, startHome(db, "b1", known));
    expect(asked).toEqual([["home_page", "b1", true]]);
    expect(panels.orders).toEqual([...known.slice(0, -1), { day: "2026-12-27", count: 57 }]);
  });

  it("counts all eight days once more on the first refresh after midnight", async () => {
    const { db, asked } = database(answer({ order_days: days("2026-12-28", 20) }));
    const panels = await loadHomePanels(db, me, null, board, days("2026-12-27"));
    expect(asked).toEqual([
      ["home_page", null, true],
      ["home_page", null, false],
    ]);
    expect(panels.orders).toEqual(days("2026-12-28", 20));
  });

  it("keeps the orders from someone without the right to see them", async () => {
    rights = [];
    const { db } = database();
    const closed = { ...board, can: { stages: false } } as unknown as TodayBoard;
    const panels = await loadHomePanels(db, me, null, closed);
    expect([panels.workspaces, panels.leads, panels.delayed, panels.orders]).toEqual([
      null,
      null,
      null,
      null,
    ]);
  });

  it("leaves the panels out when the read fails, and still shows the announcements", async () => {
    const { db } = database(null, { message: "timeout" });
    const panels = await loadHomePanels(db, me, null, board);
    expect([panels.workspaces, panels.orders]).toEqual([null, null]);
    expect(panels.announcements).toHaveLength(1);
  });
});

describe("the locations to choose from on Home", () => {
  const named = { locations: ["b1", "b2", "b3"].map((id) => ({ id, name: id })) };

  it("are the person's own, not every location whose orders they take", () => {
    expect(ownLocations({ branchIds: ["b1", "b3"] }, named)?.map((b) => b.id)).toEqual([
      "b1",
      "b3",
    ]);
  });

  it("are left out for one location, and when Home could not be read", () => {
    expect(ownLocations({ branchIds: ["b1"] }, named)).toBeUndefined();
    expect(ownLocations({ branchIds: ["b1", "b2"] }, null)).toBeUndefined();
    expect(ownLocations({ branchIds: ["b1", "b2"] }, { locations: null })).toBeUndefined();
  });
});
