import { describe, expect, it, vi } from "vitest";
import type { SupabaseClient } from "@supabase/supabase-js";
import type { StaffAccess } from "@/core/auth/access";
import type { TodayBoard } from "../model";
import { loadHomePanels, startHomePanels } from "./home";

vi.mock("server-only", () => ({}));
vi.mock("@/core/auth/access", () => ({ can: () => true }));
vi.mock("@/modules/jobs/server/data", () => ({
  loadContext: async () => ({
    workspaces: [{ id: "w1", name: "Repairs", branchIds: ["b1", "b2"] }],
    settings: { autoCancelAt: "03:00", countryCode: "91" },
  }),
}));

const me = { tenantId: "t1", jobBranchIds: ["b1", "b2"] } as unknown as StaffAccess;
const board = {
  today: "2026-12-27",
  time_zone: "Asia/Kolkata",
  can: { stages: false },
  branches: [{ id: "b1" }, { id: "b2" }],
} as unknown as TodayBoard;

function database() {
  const asked: Array<[string, unknown]> = [];
  const db = {
    rpc: async (name: string, args?: Record<string, unknown>) => {
      asked.push([name, args?.p_branch_id]);
      return name === "workspace_board"
        ? { data: { stages: [], jobs: [] }, error: null }
        : { data: [], error: null };
    },
  } as unknown as SupabaseClient;
  return { db, boards: () => asked.filter(([n]) => n === "workspace_board").map(([, b]) => b) };
}

describe("home panels started beside the Today board", () => {
  it("asks for the workspaces before the Today board has answered, and only once", async () => {
    const { db, boards } = database();
    const started = startHomePanels(db, me, null);
    await started.boards;
    expect(boards()).toEqual([null]);
    const panels = await loadHomePanels(db, me, null, board, null, started);
    expect(panels.workspaces).toEqual([{ id: "w1", name: "Repairs", open: 0, delayed: 0 }]);
    expect(boards()).toEqual([null]);
  });

  it("reads them again when the page falls back to another choice of location", async () => {
    const { db, boards } = database();
    const started = startHomePanels(db, me, "b9");
    const panels = await loadHomePanels(db, me, null, board, null, started);
    expect(panels.workspaces).toHaveLength(1);
    // The location that is not the person's asked nothing; the answer is for all their locations.
    expect(boards()).toEqual([null]);
  });

  it("still reads everything itself without a start (the live refresh)", async () => {
    const { db, boards } = database();
    await loadHomePanels(db, me, "b1", board);
    expect(boards()).toEqual(["b1"]);
  });
});
