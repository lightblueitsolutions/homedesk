import { describe, expect, it, vi } from "vitest";
import { handleSettings, type Db, type Who } from "./handler";

const W = "11111111-1111-4111-8111-111111111111";
const owner: Who = { tenantId: "t-1", isOwner: true, permissions: {} };
const manager: Who = {
  tenantId: "t-1",
  isOwner: false,
  permissions: { "field.manage_vehicles": "full" },
};
const nobody: Who = { tenantId: "t-1", isOwner: false, permissions: {} };

function fakeDb(
  result: { data?: unknown; error?: { code?: string; message: string } | null } = {},
) {
  const calls: Array<[string, unknown]> = [];
  const final = Promise.resolve({ data: result.data ?? [], error: result.error ?? null });
  const query = Object.assign(final, {
    eq: (c: string, v: string) => (calls.push(["eq", [c, v]]), query),
    order: (c: string) => (calls.push(["order", c]), query),
  });
  const single = () =>
    Promise.resolve({ data: result.data ?? { id: "x" }, error: result.error ?? null });
  const db = {
    from: (t: string) => ({
      select: (c: string) => (calls.push(["select", [t, c]]), query),
      insert: (row: Record<string, unknown>) => (
        calls.push(["insert", [t, row]]),
        { select: () => ({ single }) }
      ),
      update: (p: Record<string, unknown>) => ({
        eq: (c: string, v: string) => (
          calls.push(["update", [t, p, c, v]]),
          { select: () => ({ single }) }
        ),
      }),
    }),
    rpc: vi.fn(async () => ({ error: result.error ?? null })),
  } as unknown as Db;
  return { db, calls };
}

describe("settings door", () => {
  it("refuses a person without the table's permission", async () => {
    const { db } = fakeDb();
    expect((await handleSettings(nobody, db, { op: "list", table: "vehicles" })).status).toBe(403);
    expect(
      (await handleSettings(manager, db, { op: "list", table: "workspace_stages" })).status,
    ).toBe(403);
    expect((await handleSettings(manager, db, { op: "list", table: "vehicles" })).status).toBe(200);
    expect(
      (await handleSettings(owner, db, { op: "list", table: "workspace_stages" })).status,
    ).toBe(200);
  });

  it("refuses unknown tables and unknown columns", async () => {
    const { db, calls } = fakeDb();
    expect((await handleSettings(owner, db, { op: "list", table: "tenants" })).status).toBe(400);
    expect(
      (
        await handleSettings(owner, db, {
          op: "insert",
          table: "vehicles",
          row: { name: "V", tenant_id: "other" },
        })
      ).status,
    ).toBe(400);
    expect(
      (
        await handleSettings(owner, db, {
          op: "update",
          table: "vehicles",
          id: W,
          patch: { created_by: W },
        })
      ).status,
    ).toBe(400);
    expect(calls).toEqual([]);
  });

  it("adds the company from the sign-in, never from the request", async () => {
    const { db, calls } = fakeDb();
    await handleSettings(owner, db, {
      op: "insert",
      table: "vehicles",
      row: { name: "Van", vehicle_number: "KL 01 AB 1234" },
    });
    expect(calls[0]).toEqual([
      "insert",
      ["vehicles", { name: "Van", vehicle_number: "KL 01 AB 1234", tenant_id: "t-1" }],
    ]);
  });

  it("branches are read-only and need a settings or vehicle permission", async () => {
    const { db } = fakeDb();
    expect((await handleSettings(manager, db, { op: "list", table: "branches" })).status).toBe(200);
    expect((await handleSettings(nobody, db, { op: "list", table: "branches" })).status).toBe(403);
    expect(
      (await handleSettings(owner, db, { op: "insert", table: "branches", row: { name: "x" } }))
        .status,
    ).toBe(403);
  });

  it("checks filters and ids", async () => {
    const { db, calls } = fakeDb();
    expect(
      (
        await handleSettings(owner, db, {
          op: "list",
          table: "workspace_stages",
          filter: { name: "x" },
        })
      ).status,
    ).toBe(400);
    expect(
      (
        await handleSettings(owner, db, {
          op: "list",
          table: "workspace_stages",
          filter: { workspace_id: "none" },
        })
      ).body,
    ).toEqual({ rows: [] });
    expect(
      (
        await handleSettings(owner, db, {
          op: "update",
          table: "vehicles",
          id: "not-an-id",
          patch: { name: "V" },
        })
      ).status,
    ).toBe(400);
    await handleSettings(owner, db, {
      op: "list",
      table: "workspace_stages",
      filter: { workspace_id: W },
    });
    expect(calls).toContainEqual(["eq", ["workspace_id", W]]);
  });

  it("re-orders only with the settings permission and real ids", async () => {
    const { db } = fakeDb();
    expect(
      (await handleSettings(manager, db, { op: "reorder", workspaceId: W, stageIds: [W] })).status,
    ).toBe(403);
    expect(
      (await handleSettings(owner, db, { op: "reorder", workspaceId: W, stageIds: ["x"] })).status,
    ).toBe(400);
    expect(
      (await handleSettings(owner, db, { op: "reorder", workspaceId: W, stageIds: [W] })).status,
    ).toBe(200);
  });

  it("sets every workspace's payment default in one statement (review S4)", async () => {
    const calls: unknown[] = [];
    const db = {
      from: (t: string) => ({
        update: (p: Record<string, unknown>) => ({
          eq: (c: string, v: string) => ({
            neq: (c2: string, v2: unknown) => (
              calls.push([t, p, c, v, c2, v2]),
              Promise.resolve({ error: null })
            ),
          }),
        }),
      }),
    } as unknown as Db;
    expect(
      (await handleSettings(manager, db, { op: "payment_default_all", isAdvance: true })).status,
    ).toBe(403);
    expect(
      (await handleSettings(owner, db, { op: "payment_default_all", isAdvance: "yes" })).status,
    ).toBe(400);
    expect(
      (await handleSettings(owner, db, { op: "payment_default_all", isAdvance: true })).status,
    ).toBe(200);
    expect(calls).toEqual([
      [
        "workspaces",
        { is_advance_payment_default: true },
        "tenant_id",
        "t-1",
        "is_advance_payment_default",
        true,
      ],
    ]);
  });

  it("turns database refusals into plain answers", async () => {
    const forbid = fakeDb({ error: { code: "42501", message: "permission denied" } }).db;
    expect(
      (
        await handleSettings(owner, forbid, {
          op: "update",
          table: "vehicles",
          id: W,
          patch: { name: "V" },
        })
      ).body,
    ).toEqual({ error: "forbidden" });
    const dup = fakeDb({
      error: { code: "23505", message: "duplicate key value violates unique constraint" },
    }).db;
    expect(
      (await handleSettings(owner, dup, { op: "insert", table: "vehicles", row: { name: "V" } }))
        .body,
    ).toEqual({ error: "duplicate" });
    const rule = fakeDb({
      error: {
        code: "23514",
        message: "A workspace can have at most 3 Quick Entry buttons switched on.",
      },
    }).db;
    expect(
      (
        await handleSettings(owner, rule, {
          op: "insert",
          table: "quick_entry_buttons",
          row: { label: "x" },
        })
      ).body,
    ).toEqual({
      error: "refused",
      message: "A workspace can have at most 3 Quick Entry buttons switched on.",
    });
    const raw = fakeDb({
      error: { code: "23514", message: 'new row for relation "x" violates check constraint "y"' },
    }).db;
    expect(
      (
        await handleSettings(owner, raw, {
          op: "insert",
          table: "quick_entry_buttons",
          row: { label: "x" },
        })
      ).body,
    ).toEqual({ error: "invalid" });
  });

  it("workspaces: marks the ones that have jobs, and trims a new name (DL-430)", async () => {
    const tables: Record<string, Record<string, unknown>[]> = {
      workspaces: [
        { id: "w1", display_name: "Deliveries" },
        { id: "w2", display_name: "Home visits" },
        { id: "w3", display_name: "Unused" },
      ],
      job_number_counters: [
        { workspace_id: "w1", last_number: 12 },
        { workspace_id: "w3", last_number: 0 },
      ],
    };
    const updates: Record<string, unknown>[] = [];
    const db = {
      from: (t: string) => {
        const q = Object.assign(Promise.resolve({ data: tables[t] ?? [], error: null }), {
          eq: () => q,
          order: () => q,
        });
        return {
          select: () => q,
          update: (p: Record<string, unknown>) => (
            updates.push(p),
            {
              eq: () => ({
                select: () => ({ single: () => Promise.resolve({ data: { id: W }, error: null }) }),
              }),
            }
          ),
        };
      },
    } as unknown as Db;
    const res = await handleSettings(owner, db, { op: "list", table: "workspaces" });
    expect(res.status).toBe(200);
    expect(
      (res.body.rows as Array<{ id: string; has_jobs: boolean }>).map((r) => r.has_jobs),
    ).toEqual([true, false, false]);
    await handleSettings(owner, db, {
      op: "update",
      table: "workspaces",
      id: W,
      patch: { display_name: "  Home care  " },
    });
    expect(updates).toEqual([{ display_name: "Home care" }]);
    // has_jobs is read only: sending it is refused like any unknown column.
    expect(
      (
        await handleSettings(owner, db, {
          op: "update",
          table: "workspaces",
          id: W,
          patch: { has_jobs: false },
        })
      ).status,
    ).toBe(400);
  });
  it("workspace payment and job rules: the Owner only, a settings manager is refused (DL-1905)", async () => {
    const settingsManager: Who = {
      tenantId: "t-1",
      isOwner: false,
      permissions: { "access.manage_settings": "full" },
    };
    for (const patch of [
      { payment_collect_stage_id: W },
      { completion_rule: "assigned_only" },
      { is_field_payment_allowed: false },
      { pending_auto_cancel_at: "05:00" },
    ]) {
      const { db, calls } = fakeDb();
      const r = await handleSettings(settingsManager, db, {
        op: "update",
        table: "workspaces",
        id: W,
        patch,
      });
      expect(r.status).toBe(403);
      expect(calls.some(([k]) => k === "update")).toBe(false);
      const ins = await handleSettings(settingsManager, db, {
        op: "insert",
        table: "workspaces",
        row: { display_name: "New line", job_number_prefix: "NL", ...patch },
      });
      expect(ins.status).toBe(403);
    }
    // The same manager still renames a workspace and switches its pending leads.
    const { db } = fakeDb();
    expect(
      (
        await handleSettings(settingsManager, db, {
          op: "update",
          table: "workspaces",
          id: W,
          patch: { display_name: "Visits", is_pending_leads_on: true },
        })
      ).status,
    ).toBe(200);
    // The Owner sets the rules.
    const o = fakeDb();
    expect(
      (
        await handleSettings(owner, o.db, {
          op: "update",
          table: "workspaces",
          id: W,
          patch: { payment_collect_stage_id: W, completion_rule: "anyone_allowed" },
        })
      ).status,
    ).toBe(200);
  });
});
