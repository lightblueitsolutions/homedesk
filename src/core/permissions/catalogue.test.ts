import { readFileSync } from "node:fs";
import { join } from "node:path";
import { describe, expect, it } from "vitest";
import { t } from "@/core/i18n";
import { permissionLabel } from "@/modules/access/ui/admin/permission-label";
import { MODULE_GROUPS, REPORT_GROUPS, SWITCH_CARDS, catalogueKeys, scopesFor } from "./catalogue";

// The database fixture of gate G7 lists every key the database holds, with the default of each
// built-in role (Branch Manager, Receptionist, Cashier, Verifier, Field Staff). 20_permissions fails
// when the database has a key the fixture lacks; this test fails when the code catalogue differs from
// the fixture. Together: code catalogue = database list (DL-2951).
const fixture = readFileSync(
  join(__dirname, "../../../supabase/tests/database/20_permissions.test.sql"),
  "utf8",
);
const matrix = new Map(
  [...fixture.matchAll(/\('([a-z_]+\.[a-z_]+)',\s*'([YBOV-]{5})'\)/g)].map(
    (m) => [m[1] as string, m[2] as string] as const,
  ),
);
const ROLES = ["branch_manager", "receptionist", "cashier", "verifier", "field_staff"];

function defaults(roleIndex: number): Record<string, string> {
  const out: Record<string, string> = {};
  for (const [key, cells] of matrix) {
    const c = cells[roleIndex];
    if (c === "-") continue;
    out[key] = c === "O" ? "own" : c === "V" ? "verification_only" : "full";
  }
  return out;
}

describe("permission catalogue (standard 6.1)", () => {
  it("places every database key exactly once, and nothing else", () => {
    const keys = catalogueKeys();
    expect(new Set(keys).size).toBe(keys.length);
    expect([...keys].sort()).toEqual([...matrix.keys()].sort());
  });

  it("keeps extra columns to two per group, and only uses its own columns", () => {
    for (const g of MODULE_GROUPS) {
      expect(g.extraColumns.length).toBeLessThanOrEqual(2);
      const allowed = new Set([
        "view",
        "create",
        "edit",
        "delete",
        "approve",
        "export",
        ...g.extraColumns.map((c) => c.id),
      ]);
      for (const r of g.rows) for (const c of Object.keys(r.cells)) expect(allowed).toContain(c);
    }
  });

  it("has a label for every group, row, column, right, limit, switch card and report", () => {
    const resolves = (k: string) => expect(t(k), k).not.toBe(k);
    for (const g of MODULE_GROUPS) {
      resolves(`roles.groups.${g.id}`);
      for (const c of g.extraColumns) resolves(`roles.columns.${c.id}`);
      for (const r of g.rows) {
        resolves(`roles.rows.${r.id}`);
        for (const s of r.subs) {
          if (s.kind === "limit") resolves(`roles.limits.${s.key.replace(".", "_")}__${s.scope}`);
        }
      }
    }
    for (const c of SWITCH_CARDS) resolves(`roles.switches.${c.id}`);
    for (const g of REPORT_GROUPS) {
      resolves(`roles.reports.groups.${g.id}`);
      for (const r of g.rows) resolves(`roles.reports.rows.${r.id}`);
    }
    for (const key of catalogueKeys()) expect(permissionLabel(key), key).not.toBe(key);
  });

  it("mirrors the database's scopes (app.permission_scopes)", () => {
    expect(scopesFor("jobs.move_stage")).toEqual(["full", "own", "verification_only"]);
    expect(scopesFor("jobs.cancel")).toEqual(["full", "own"]);
    expect(scopesFor("money.record_payment")).toEqual(["full", "own"]);
    expect(scopesFor("customers.view")).toEqual(["full", "own"]);
    expect(scopesFor("loyalty.redeem_points")).toEqual(["full", "own"]);
    expect(scopesFor("jobs.dispatch")).toEqual(["full"]);
  });

  it.each(ROLES.map((r, i) => [r, i] as const))(
    "the %s defaults fit the grid: every limit has a place, and Auto-View holds",
    (_role, i) => {
      const rights = defaults(i);
      for (const [key, scope] of Object.entries(rights)) {
        expect(scopesFor(key), `${key} ${scope}`).toContain(scope);
      }
      for (const g of MODULE_GROUPS)
        for (const row of g.rows) {
          const view = row.cells.view;
          if (!view) continue;
          const others = [
            ...Object.entries(row.cells)
              .filter(([c]) => c !== "view")
              .map(([, k]) => k),
            ...row.subs.filter((s) => s.kind === "access").map((s) => s.key),
          ];
          if (others.some((k) => k && rights[k]))
            expect(rights[view], `${row.id} view`).toBeDefined();
        }
    },
  );
});
