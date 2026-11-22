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
});
