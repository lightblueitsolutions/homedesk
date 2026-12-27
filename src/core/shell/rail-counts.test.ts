// The menu's numbers and workspace rows: what is shown, and how many questions it takes (DL-5744).
import type { SupabaseClient } from "@supabase/supabase-js";
import { describe, expect, it } from "vitest";
import { loadMenuNumbers } from "./rail-counts";

type Answer = { data?: unknown; count?: number | null; error?: unknown };
type Call = { table: string; columns: string; head: boolean; filters: string[] };

/** A database that notes each question and answers it from `answer`. */
function fakeDb(answer: (c: Call) => Answer) {
  const calls: Call[] = [];
  const from = (table: string) => {
    const c: Call = { table, columns: "", head: false, filters: [] };
    const q = {
      select(columns: string, o?: { head?: boolean }) {
        c.columns = columns;
        c.head = o?.head ?? false;
        calls.push(c);
        return q;
      },
      then: (ok: (a: Answer) => unknown, no: (e: unknown) => unknown) =>
        Promise.resolve({ data: null, count: null, error: null, ...answer(c) }).then(ok, no),
    } as Record<string, unknown>;
    for (const f of ["eq", "is", "in", "order", "limit"])
      q[f] = (...a: unknown[]) => (c.filters.push([f, ...a].join(" ")), q);
    return q;
  };
  return { db: { from } as unknown as SupabaseClient, calls };
}

const spaces = [
  { id: "w1", display_name: "Home Lab", sort_order: 1, branch_workspaces: [{ branch_id: "b1" }] },
  { id: "w2", display_name: "Nursing", sort_order: 2, branch_workspaces: [{ branch_id: "b9" }] },
  { id: "w3", display_name: "Pharmacy", sort_order: 3, branch_workspaces: [] },
];

describe("the menu's numbers", () => {
  it("shows the workspaces of the person's own branches with what waits in each, in four questions", async () => {
    const { db, calls } = fakeDb((c) =>
      c.table === "jobs"
        ? {
            data: [{ workspace_id: "w1" }, { workspace_id: "w1" }, { workspace_id: "w2" }],
            count: 3,
          }
        : c.table === "workspaces"
          ? { data: spaces }
          : { count: c.table === "leads" ? 4 : 0 },
    );
    expect(await loadMenuNumbers(db, "me", ["b1", "b2"])).toEqual({
      railCounts: { "jobs-home": { count: 3, alert: true }, "leads-mine": { count: 4 } },
      workspaces: [{ id: "w1", name: "Home Lab", pending: 2 }],
    });
    expect(calls.map((c) => c.table).sort()).toEqual(["complaints", "jobs", "leads", "workspaces"]);
    // Only workspaces that are on, and only the branches they are switched on in.
    expect(calls.find((c) => c.table === "workspaces")!.filters).toEqual(
      expect.arrayContaining(["eq is_active true", "eq branch_workspaces.is_enabled true"]),
    );
    expect(calls.find((c) => c.table === "leads")!.filters).toContain("eq owner_staff_id me");
  });

  it("asks for no workspace and no order row when the person may not open Workspace home", async () => {
    const { db, calls } = fakeDb((c) => ({ count: c.table === "jobs" ? 2 : 0 }));
    expect(await loadMenuNumbers(db, "me", null)).toEqual({
      railCounts: { "jobs-home": { count: 2, alert: true } },
      workspaces: [],
    });
    expect(calls.map((c) => c.table).sort()).toEqual(["complaints", "jobs", "leads"]);
    expect(calls.every((c) => c.head)).toBe(true);
  });

  it("counts each workspace exactly when more wait than one list holds", async () => {
    const { db } = fakeDb((c) => {
      if (c.table === "workspaces") return { data: spaces };
      if (c.table !== "jobs") return { count: 0 };
      if (c.head) return { count: 1234 };
      return { data: Array.from({ length: 1000 }, () => ({ workspace_id: "w1" })), count: 1300 };
    });
    const { railCounts, workspaces } = await loadMenuNumbers(db, "me", ["b1"]);
    expect(railCounts["jobs-home"]).toEqual({ count: 1300, alert: true });
    expect(workspaces).toEqual([{ id: "w1", name: "Home Lab", pending: 1234 }]);
  });

  it("leaves a number off when it cannot be read, and never fails", async () => {
    const { db } = fakeDb(() => ({ error: { message: "no" }, count: 7, data: null }));
    expect(await loadMenuNumbers(db, "me", ["b1"])).toEqual({ railCounts: {}, workspaces: [] });
  });
});
