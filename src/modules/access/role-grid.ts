// The Role Master grid's rules (standard 6.3), framework-free so they can be tested without a
// browser. The grid's rows, columns, switches and reports all come from the code catalogue
// (src/core/permissions/catalogue.ts, standard 6.1); this file only decides what each control
// shows and what a tap changes.
//
// Grants are a map of permission key -> scope ("full", "own", "verification_only"). A key that is
// not in the map is off.

import {
  ALL_PERMISSIONS,
  GROUP_EXTRAS,
  GROUPS,
  PERMISSIONS,
  SETTINGS_LEGACY,
  SETTINGS_PERMISSIONS,
  REPORT_GROUPS,
  ROWS,
  SWITCH_CARDS,
  VERBS,
  scopesOf,
  settingActions,
  type PermissionDef,
  type Scope,
} from "@/core/permissions/catalogue";
import {
  SETTINGS_GROUPS,
  SETTINGS_SCREENS,
  type ScreenAction,
  type SettingsHead,
} from "@/core/nav/settings-screens";

export type Grants = Record<string, Scope>;
export type TriState = "on" | "some" | "off";

/** A grid column: Full access, a standard verb, or one of the group's own extras. */
export type ColumnId = (typeof VERBS)[number] | `x:${string}`;

export interface GridRow {
  id: string;
  group: string;
  area: string;
  /** Column -> key. A column missing here is "does not apply" (shown disabled). */
  cells: Partial<Record<ColumnId, string>>;
  /** Sub-permissions under "More permissions" that grant something extra. */
  access: string[];
  /** Sub-permissions that limit the role. Never turned on by Full access. */
  limits: string[];
}

export interface GridGroup {
  id: string;
  columns: ColumnId[];
  rows: GridRow[];
}

/** Every grid group with its columns (standard verbs, then the group's own) and rows. */
export function buildGroups(): GridGroup[] {
  return GROUPS.map((g) => {
    const rows = ROWS.filter((r) => r.group === g).map<GridRow>((r) => {
      const mine = PERMISSIONS.filter((p) => "row" in p.place && p.place.row === r.id);
      const cells: Partial<Record<ColumnId, string>> = {};
      for (const p of mine) {
        if (p.place.kind === "verb") cells[p.place.verb] = p.key;
        if (p.place.kind === "extra") cells[`x:${p.place.column}`] = p.key;
      }
      return {
        id: r.id,
        group: g,
        area: r.area,
        cells,
        access: mine.filter((p) => p.place.kind === "access").map((p) => p.key),
        limits: mine.filter((p) => p.place.kind === "limit").map((p) => p.key),
      };
    });
    const columns: ColumnId[] = [
      ...VERBS,
      ...(GROUP_EXTRAS[g] ?? []).map((c) => `x:${c}` as ColumnId),
    ];
    return { id: g, columns, rows };
  });
}

/** The standard verb columns shown in every group card, in order. */
export const STANDARD_COLUMNS: readonly ColumnId[] = VERBS;

const add = (g: Grants, key: string): Grants =>
  key in g ? g : { ...g, [key]: (scopesOf(key)[0] ?? "full") as Scope };
const drop = (g: Grants, key: string): Grants => {
  if (!(key in g)) return g;
  const next = { ...g };
  delete next[key];
  return next;
};
const triOf = (on: number, total: number): TriState =>
  total === 0 || on === 0 ? "off" : on === total ? "on" : "some";

/** The keys Full access turns on: every cell and every "access" sub-permission (never a limit). */
export function rowFullKeys(row: GridRow): string[] {
  return [...Object.values(row.cells), ...row.access] as string[];
}

export function rowState(row: GridRow, g: Grants): TriState {
  const keys = rowFullKeys(row);
  return triOf(keys.filter((k) => k in g).length, keys.length);
}

/** Full access on: every cell and access sub-permission on (scopes kept). Off: the whole row, limits too. */
export function setRowFull(row: GridRow, g: Grants, on: boolean): Grants {
  let next = g;
  if (on) for (const k of rowFullKeys(row)) next = add(next, k);
  else for (const k of [...rowFullKeys(row), ...row.limits]) next = drop(next, k);
  return next;
}

/**
 * One cell or sub-permission of a row. Auto-View (standard 6.3): turning on anything in a row turns
 * on its View; turning View off clears the row, sub-permissions included.
 */
export function setRowKey(row: GridRow, g: Grants, key: string, on: boolean): Grants {
  const view = row.cells.view;
  if (on) {
    let next = add(g, key);
    if (view && key !== view) next = add(next, view);
    return next;
  }
  if (view && key === view) return setRowFull(row, g, false);
  return drop(g, key);
}

export function groupState(group: GridGroup, g: Grants): TriState {
  const keys = group.rows.flatMap(rowFullKeys);
  return triOf(keys.filter((k) => k in g).length, keys.length);
}

export function setGroupFull(group: GridGroup, g: Grants, on: boolean): Grants {
  return group.rows.reduce((acc, r) => setRowFull(r, acc, on), g);
}

/** "Select all" for one column, over the given groups (one group card, or the whole grid). */
export function columnState(groups: GridGroup[], col: ColumnId, g: Grants): TriState {
  const keys = groups.flatMap((gr) => gr.rows.map((r) => r.cells[col]).filter(Boolean)) as string[];
  return triOf(keys.filter((k) => k in g).length, keys.length);
}

export function setColumn(groups: GridGroup[], col: ColumnId, g: Grants, on: boolean): Grants {
  let next = g;
  for (const gr of groups)
    for (const r of gr.rows) {
      const k = r.cells[col];
      if (k) next = setRowKey(r, next, k, on);
    }
  return next;
}

/** True when the column applies to at least one row of the groups (else its Select All is disabled). */
export function columnApplies(groups: GridGroup[], col: ColumnId): boolean {
  return groups.some((gr) => gr.rows.some((r) => Boolean(r.cells[col])));
}

// ------------------------------------------------------------------------------- Other switches

export function switchCards(): Array<{ id: string; keys: string[] }> {
  return SWITCH_CARDS.map((c) => ({
    id: c,
    keys: PERMISSIONS.filter((p) => p.place.kind === "switch" && p.place.card === c).map(
      (p) => p.key,
    ),
  }));
}

export function keysState(keys: string[], g: Grants): TriState {
  return triOf(keys.filter((k) => k in g).length, keys.length);
}

export function setKeys(keys: string[], g: Grants, on: boolean): Grants {
  return keys.reduce((acc, k) => (on ? add(acc, k) : drop(acc, k)), g);
}

// ------------------------------------------------------------------------------- Reports

export type ReportCol = "view" | "export" | "schedule" | "share";
export const REPORT_COLUMNS: readonly ReportCol[] = ["view", "export", "schedule", "share"];

export interface ReportRow {
  id: string;
  group: string;
  cells: Partial<Record<ReportCol, string>>;
}

export const MASTER_VIEW = "insights.view_reports";
export const MASTER_EXPORT = "insights.export_data";

export function buildReports(): Array<{ id: string; rows: ReportRow[] }> {
  return REPORT_GROUPS.map((rg) => ({
    id: rg.id,
    rows: rg.reports.map((rep) => {
      const cells: Partial<Record<ReportCol, string>> = {};
      for (const p of PERMISSIONS)
        if (p.place.kind === "report" && p.place.report === rep) cells[p.place.verb] = p.key;
      return { id: rep, group: rg.id, cells };
    }),
  }));
}

/**
 * Reports the master keys cover in the database: every report with its own per-report keys
 * (reports.<report>.*). Money reports keep their own key and are not covered (DL-3204).
 */
export function masterCovers(row: ReportRow): boolean {
  return Object.values(row.cells).every((k) => k?.startsWith("reports."));
}

/** Who a report cell reads on for: its own key, or the matching master key where it covers. */
export function reportCellOn(row: ReportRow, col: ReportCol, g: Grants): boolean {
  const own = row.cells[col];
  if (!own) return false;
  if (own in g) return true;
  if (!masterCovers(row)) return false;
  return col === "view" ? MASTER_VIEW in g : col === "export" ? MASTER_EXPORT in g : false;
}

/** A cell the master switch already gives: shown on and locked until the master is turned off. */
export function reportCellByMaster(row: ReportRow, col: ReportCol, g: Grants): boolean {
  const own = row.cells[col];
  return (
    Boolean(own) &&
    !(own! in g) &&
    masterCovers(row) &&
    (col === "view" ? MASTER_VIEW in g : col === "export" ? MASTER_EXPORT in g : false)
  );
}

export function reportRowState(row: ReportRow, g: Grants): TriState {
  const cols = REPORT_COLUMNS.filter((c) => row.cells[c]);
  return triOf(cols.filter((c) => reportCellOn(row, c, g)).length, cols.length);
}

/** One report cell, with Auto-View: Download turns View on; View off turns the row's own keys off. */
export function setReportCell(row: ReportRow, g: Grants, col: ReportCol, on: boolean): Grants {
  const key = row.cells[col];
  if (!key) return g;
  if (on) {
    let next = add(g, key);
    if (col !== "view" && row.cells.view) next = add(next, row.cells.view);
    return next;
  }
  if (col === "view") return setReportRow(row, g, false);
  return drop(g, key);
}

export function setReportRow(row: ReportRow, g: Grants, on: boolean): Grants {
  return Object.values(row.cells).reduce<Grants>(
    (acc, k) => (k ? (on ? add(acc, k) : drop(acc, k)) : acc),
    g,
  );
}

export function reportGroupState(rows: ReportRow[], g: Grants): TriState {
  const cells = rows.flatMap((r) =>
    REPORT_COLUMNS.filter((c) => r.cells[c]).map((c) => reportCellOn(r, c, g)),
  );
  return triOf(cells.filter(Boolean).length, cells.length);
}

export function reportColumnState(rows: ReportRow[], col: ReportCol, g: Grants): TriState {
  const cells = rows.filter((r) => r.cells[col]).map((r) => reportCellOn(r, col, g));
  return triOf(cells.filter(Boolean).length, cells.length);
}

export function setReportColumn(rows: ReportRow[], col: ReportCol, g: Grants, on: boolean): Grants {
  return rows.reduce((acc, r) => setReportCell(r, acc, col, on), g);
}

/**
 * "Full access to all reports" (standard 6.3): both master keys (every report, later ones too)
 * and every report the masters do not cover. "Some" when part of that is on.
 */
export function masterState(reports: ReportRow[], g: Grants): TriState {
  const parts = [
    MASTER_VIEW in g,
    MASTER_EXPORT in g,
    ...reports
      .filter((r) => !masterCovers(r))
      .flatMap((r) => Object.values(r.cells).map((k) => Boolean(k && k in g))),
  ];
  return triOf(parts.filter(Boolean).length, parts.length);
}

export function setMaster(reports: ReportRow[], g: Grants, on: boolean): Grants {
  let next = on
    ? add(add(g, MASTER_VIEW), MASTER_EXPORT)
    : drop(drop(g, MASTER_VIEW), MASTER_EXPORT);
  for (const r of reports.filter((x) => !masterCovers(x))) next = setReportRow(r, next, on);
  return next;
}

// ------------------------------------------------------------------------------- Settings

/**
 * Standard 6.1 §8.6: every Settings screen as a row with View, Create/Edit and Delete. A screen
 * with its own keys (catalogue SETTINGS_WIRED) can be switched cell by cell; what already gives it
 * today (its legacy key, for example Company settings) shows its cells on and locked; a screen
 * that is the Owner's alone today shows "Owner only".
 */
export const SETTING_COLUMNS: readonly ScreenAction[] = ["view", "manage", "delete"];

export interface SettingRow {
  /** The screen's key prefix. */
  id: string;
  navId: string;
  group: string;
  /** The screen's own keys, per column (wired screens only). */
  cells: Partial<Record<ScreenAction, string>>;
  /** The columns the screen has (§8.5 table), without a Delete that nothing asks for. */
  applies: readonly ScreenAction[];
  /** The key that already gives the whole screen, or null when it is the Owner's alone today. */
  legacy: string | null;
}

export interface SettingGroup {
  id: string;
  head: SettingsHead;
  rows: SettingRow[];
}

export function buildSettings(): SettingGroup[] {
  return SETTINGS_GROUPS.map((sg) => ({
    id: sg.id,
    head: sg.head,
    rows: SETTINGS_SCREENS.filter((sc) => sc.group === sg.id).map((sc) => {
      const cells: Partial<Record<ScreenAction, string>> = {};
      for (const p of SETTINGS_PERMISSIONS)
        if (p.place.kind === "setting" && p.place.screen === sc.prefix)
          cells[p.place.action] = p.key;
      return {
        id: sc.prefix,
        navId: sc.navId,
        group: sg.id,
        cells,
        applies: settingActions(sc),
        legacy: SETTINGS_LEGACY[sc.prefix] ?? null,
      };
    }),
  })).filter((g) => g.rows.length > 0);
}

/** A screen whose cells can be switched one by one (it has its own keys). */
export const settingWired = (row: SettingRow) => Object.keys(row.cells).length > 0;

/** Why a cell cannot be switched here, if it cannot. */
export function settingCellLock(
  row: SettingRow,
  col: ScreenAction,
  g: Grants,
): "na" | "owner" | "legacy" | null {
  if (!row.applies.includes(col)) return "na";
  if (row.legacy && row.legacy in g) return "legacy";
  if (!row.cells[col]) return row.legacy ? "legacy" : "owner";
  return null;
}

/** On for this role: its own key, View given by Create/Edit or Delete, or the legacy key. */
export function settingCellOn(row: SettingRow, col: ScreenAction, g: Grants): boolean {
  if (!row.applies.includes(col)) return false;
  if (row.legacy && row.legacy in g) return true;
  const own = row.cells[col];
  if (own && own in g) return true;
  if (col === "view")
    return Boolean(
      (row.cells.manage && row.cells.manage in g) || (row.cells.delete && row.cells.delete in g),
    );
  return false;
}

export function settingRowState(row: SettingRow, g: Grants): TriState {
  const cols = row.applies;
  return triOf(cols.filter((c) => settingCellOn(row, c, g)).length, cols.length);
}

/** One cell, with Auto-View (§8.6): Create/Edit or Delete turn View on; View off clears the row. */
export function setSettingCell(row: SettingRow, g: Grants, col: ScreenAction, on: boolean): Grants {
  const key = row.cells[col];
  if (!key || settingCellLock(row, col, g)) return g;
  if (on) {
    let next = add(g, key);
    if (col !== "view" && row.cells.view) next = add(next, row.cells.view);
    return next;
  }
  if (col === "view") return setSettingRow(row, g, false);
  return drop(g, key);
}

export function setSettingRow(row: SettingRow, g: Grants, on: boolean): Grants {
  if (row.legacy && row.legacy in g) return g;
  return Object.values(row.cells).reduce<Grants>(
    (acc, k) => (k ? (on ? add(acc, k) : drop(acc, k)) : acc),
    g,
  );
}

export function settingGroupState(rows: SettingRow[], g: Grants): TriState {
  const cells = rows.flatMap((r) => r.applies.map((c) => settingCellOn(r, c, g)));
  return triOf(cells.filter(Boolean).length, cells.length);
}

export function setSettingGroup(rows: SettingRow[], g: Grants, on: boolean): Grants {
  return rows.reduce((acc, r) => setSettingRow(r, acc, on), g);
}

// ------------------------------------------------------------------------------- Summary, New

/** Only keys the catalogue knows (anything else is dropped before saving). */
export function cleanGrants(g: Record<string, string>): Grants {
  const out: Grants = {};
  for (const [k, v] of Object.entries(g)) {
    const scopes = scopesOf(k);
    if (ALL_PERMISSIONS.some((p) => p.key === k) && (scopes as readonly string[]).includes(v))
      out[k] = v as Scope;
  }
  return out;
}

/** Live summary (standard 6.3): "12 of 40 permissions", sub-permissions and reports counted. */
export function summary(g: Grants): { on: number; total: number } {
  return {
    on: ALL_PERMISSIONS.filter((p) => p.key in g).length,
    total: ALL_PERMISSIONS.length,
  };
}

/**
 * Added to the catalogue after the role's access was last saved (standard 6.3, "New items"): off
 * for that role and badged "New" until it is next saved. Not shown when only viewing a role.
 */
export function isNewFor(def: PermissionDef | undefined, savedAt: string | null): boolean {
  if (!def || !savedAt) return false;
  return def.addedOn > savedAt.slice(0, 10);
}

export function defOf(key: string): PermissionDef | undefined {
  return ALL_PERMISSIONS.find((p) => p.key === key);
}
