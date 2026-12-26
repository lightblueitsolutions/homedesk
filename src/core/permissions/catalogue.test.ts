import { readdirSync, readFileSync } from "node:fs";
import path from "node:path";
import { describe, expect, it } from "vitest";
import { permissionCatalogueSql } from "../../../scripts/permission-catalogue-sql.ts";
import { SETTINGS_SCREENS } from "@/core/nav/settings-screens";
import {
  SETTINGS_LEGACY,
  SETTINGS_PERMISSIONS,
  SETTINGS_WIRED,
  DB_MODULES,
  GROUP_EXTRAS,
  GROUPS,
  PERMISSIONS,
  PERMISSION_KEYS,
  REPORT_GROUPS,
  ROWS,
  SWITCH_CARDS,
  moduleOf,
  settingActions,
} from "./catalogue";
import { permissionLabel } from "@/modules/access/permission-label";

const root = path.resolve(__dirname, "../../..");
const MARK_START = "-- >>> GENERATED supabase/catalogue/permission_keys.sql\n";
const MARK_END = "-- <<< GENERATED";

describe("permission catalogue (standard 6.1)", () => {
  it("the generated SQL file is up to date with the code (run npm run generate:permissions)", () => {
    const file = readFileSync(path.join(root, "supabase/catalogue/permission_keys.sql"), "utf8");
    expect(file).toBe(permissionCatalogueSql());
  });

  it("the newest migration carrying the catalogue holds exactly the generated SQL", () => {
    const dir = path.join(root, "supabase/migrations");
    const withBlock = readdirSync(dir)
      .filter((f) => f.endsWith(".sql"))
      .sort()
      .map((f) => readFileSync(path.join(dir, f), "utf8"))
      .filter((s) => s.includes(MARK_START));
    const latest = withBlock.at(-1);
    expect(latest, "no migration carries the generated catalogue").toBeDefined();
    const block = latest!.slice(
      latest!.indexOf(MARK_START) + MARK_START.length,
      latest!.indexOf(MARK_END),
    );
    expect(block).toBe(permissionCatalogueSql());
  });

  it("every key is unique, well formed and in a known module", () => {
    expect(new Set(PERMISSION_KEYS).size).toBe(PERMISSION_KEYS.length);
    for (const k of PERMISSION_KEYS) {
      expect(k).toMatch(/^[a-z_]+\.[a-z_]+(\.[a-z_]+)?$/);
      expect(DB_MODULES).toContain(moduleOf(k));
    }
  });

  it("report keys are reports.<report>.<verb> and sit on their report's row", () => {
    for (const p of PERMISSIONS) {
      if (moduleOf(p.key) === "reports") {
        expect(p.place.kind).toBe("report");
        if (p.place.kind === "report")
          expect(p.key).toBe(`reports.${p.place.report}.${p.place.verb}`);
      }
    }
  });

  it("every placement points at a known row, card, report and column", () => {
    const rows = new Set(ROWS.map((r) => r.id));
    const reports = new Set(REPORT_GROUPS.flatMap((g) => g.reports));
    for (const p of PERMISSIONS) {
      const pl = p.place;
      if (pl.kind === "verb" || pl.kind === "extra" || pl.kind === "access" || pl.kind === "limit")
        expect(rows.has(pl.row), p.key).toBe(true);
      if (pl.kind === "extra") {
        const group = ROWS.find((r) => r.id === pl.row)!.group;
        expect(GROUP_EXTRAS[group] ?? [], p.key).toContain(pl.column);
      }
      if (pl.kind === "switch") expect(SWITCH_CARDS as readonly string[]).toContain(pl.card);
      if (pl.kind === "report") expect(reports.has(pl.report), p.key).toBe(true);
    }
    for (const r of ROWS) expect(GROUPS as readonly string[]).toContain(r.group);
  });

  it("no two keys share one grid cell", () => {
    const cells = PERMISSIONS.flatMap((p) => {
      const pl = p.place;
      if (pl.kind === "verb") return [`${pl.row}/${pl.verb}`];
      if (pl.kind === "extra") return [`${pl.row}/x:${pl.column}`];
      if (pl.kind === "report") return [`r:${pl.report}/${pl.verb}`];
      if (pl.kind === "reportsMaster") return [`master/${pl.verb}`];
      return [];
    });
    expect(new Set(cells).size).toBe(cells.length);
  });

  it("at most two extra columns per group (standard 6.1)", () => {
    for (const cols of Object.values(GROUP_EXTRAS)) expect(cols.length).toBeLessThanOrEqual(2);
  });

  it("every row holds at least one key", () => {
    for (const r of ROWS)
      expect(
        PERMISSIONS.some((p) => "row" in p.place && p.place.row === r.id),
        r.id,
      ).toBe(true);
  });

  it("every key has a screen label", () => {
    for (const p of PERMISSIONS) expect(permissionLabel(p.key), p.key).not.toBe(p.key);
  });

  it("addedOn is a real date", () => {
    for (const p of PERMISSIONS) expect(Number.isNaN(Date.parse(p.addedOn)), p.key).toBe(false);
  });
});

describe("Settings screen keys (standard 6.1 §8.5/§8.6)", () => {
  it("every Settings screen says what gives it today (its key, or Owner only)", () => {
    for (const s of SETTINGS_SCREENS) expect(SETTINGS_LEGACY, s.prefix).toHaveProperty(s.prefix);
    for (const k of Object.values(SETTINGS_LEGACY))
      if (k)
        expect(
          PERMISSIONS.some((p) => p.key === k),
          k,
        ).toBe(true);
  });

  it("wired screens get settings.<screen>.<action> for what the database asks, labelled", () => {
    for (const prefix of SETTINGS_WIRED) {
      const screen = SETTINGS_SCREENS.find((s) => s.prefix === prefix);
      expect(screen, prefix).toBeTruthy();
      const keys = SETTINGS_PERMISSIONS.filter(
        (p) => p.place.kind === "setting" && p.place.screen === prefix,
      ).map((p) => p.key);
      expect(keys).toEqual(settingActions(screen!).map((a) => `settings.${prefix}.${a}`));
      for (const k of keys) expect(permissionLabel(k), k).not.toBe(k);
    }
    // Delete only where something is deleted and the database asks for the key (DL-5241).
    expect(SETTINGS_PERMISSIONS.map((p) => p.key).filter((k) => k.endsWith(".delete"))).toEqual([
      "settings.payment_modes.delete",
    ]);
    expect(SETTINGS_PERMISSIONS.every((p) => SETTINGS_WIRED.includes(p.key.split(".")[1]!))).toBe(
      true,
    );
  });

  it("an Owner-only screen is never wired here without its own database change", () => {
    for (const prefix of SETTINGS_WIRED) expect(SETTINGS_LEGACY[prefix], prefix).not.toBeNull();
  });
});
