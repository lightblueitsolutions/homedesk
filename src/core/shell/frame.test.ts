import { describe, expect, it } from "vitest";
import type { SupabaseClient } from "@supabase/supabase-js";
import { loadStaffFrame, type StaffFrame } from "./frame";
import { menuWorkspaces, railCounts } from "./rail-counts";

const frame: StaffFrame = {
  settings: null,
  branch_formats: null,
  rail_tone: "light",
  plan: null,
  landing: "/",
  branches: [],
  workspaces: [
    { id: "w1", display_name: "Deliveries", sort_order: 1 },
    { id: "w2", display_name: "Home visits", sort_order: 2 },
    { id: "w3", display_name: "Rentals", sort_order: 3 },
  ],
  branch_workspaces: [
    { branch_id: "b1", workspace_id: "w2" },
    { branch_id: "b1", workspace_id: "w1" },
    { branch_id: "b2", workspace_id: "w3" },
  ],
  buttons: [],
  button_branches: [],
  pending: { w1: 1200, w3: 4 },
  my_leads: 2,
  complaints: 0,
};

const answering = (answer: { data: unknown; error: unknown }) => {
  const asked: unknown[] = [];
  const db = {
    rpc: async (...a: unknown[]) => {
      asked.push(a);
      return answer;
    },
  } as unknown as SupabaseClient;
  return { db, asked };
};

describe("the staff frame's one read (DL-5752)", () => {
  it("asks once, for the location picked in the top bar", async () => {
    const { db, asked } = answering({ data: frame, error: null });
    expect(await loadStaffFrame(db, "b1")).toBe(frame);
    expect(asked).toEqual([["staff_frame", { p_branch_id: "b1" }]]);
  });

  it("gives nothing when it fails, and the menu then has no numbers and no workspaces", async () => {
    const { db } = answering({ data: null, error: { message: "timeout" } });
    expect(await loadStaffFrame(db, null)).toBeNull();
    expect(railCounts(null)).toEqual({});
    expect(menuWorkspaces(null, ["b1"])).toEqual([]);
  });

  it("counts every waiting lead the person may see, and leaves a zero off", () => {
    expect(railCounts(frame)).toEqual({
      "jobs-home": { count: 1204, alert: true },
      "leads-mine": { count: 2 },
    });
    expect(railCounts({ ...frame, pending: {}, my_leads: 0, complaints: 3 })).toEqual({
      "complaints-list": { count: 3, alert: true },
    });
  });

  it("lists the workspaces of the person's own locations in the company's order", () => {
    expect(menuWorkspaces(frame, ["b1"])).toEqual([
      { id: "w1", name: "Deliveries", pending: 1200 },
      { id: "w2", name: "Home visits", pending: 0 },
    ]);
    expect(menuWorkspaces(frame, [])).toEqual([]);
  });
});
