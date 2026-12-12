/**
 * Role grid rules (SaaS standard v4.1 section 6.3, DL-2956..2960), as pure functions over the role's
 * rights: `{ [key]: scope }`, the same shape the save door takes. The screen only calls these.
 *
 *  - Auto-View: turning on any other cell or sub-permission in a row turns on View (when the row has
 *    a View column). View cannot be turned off alone: turning it off clears the row.
 *  - Full access is tri-state: all of the row's columns and access sub-permissions on = on; some =
 *    "some"; none = off. Turning it on never turns on a behaviour limit; turning it off clears the
 *    row, limits included (a limit is the right's scope, so clearing the right clears it).
 *  - Group switches and per-group "Select all" columns act on every row of the group; the grid-wide
 *    column switches act on every group. All of them go through the same cell rule (so Auto-View).
 *  - Reports: the same rules per report row; the master switch is both master keys plus every report.
 */
import {
  MODULE_GROUPS,
  REPORT_GROUPS,
  REPORT_MASTER,
  SWITCH_CARDS,
  catalogueKeys,
  type LimitScope,
  type ModuleGroup,
  type ModuleRow,
  type ReportGroup,
  type ReportRow,
  type SubPermission,
} from "@/core/permissions/catalogue";

export type Rights = Readonly<Record<string, string>>;
export type TriState = "on" | "some" | "off";

const on = (r: Rights, key: string | undefined) => key !== undefined && r[key] !== undefined;

function tri(count: number, total: number): TriState {
  if (total === 0 || count === 0) return "off";
  return count === total ? "on" : "some";
}

function without(r: Rights, keys: Iterable<string>): Record<string, string> {
  const next = { ...r };
  for (const k of keys) delete next[k];
  return next;
}

function withKeys(r: Rights, keys: Iterable<string>): Record<string, string> {
  const next: Record<string, string> = { ...r };
  for (const k of keys) if (next[k] === undefined) next[k] = "full";
  return next;
}

// ---------------------------------------------------------------- module rows

/** The row's keys that Full access covers: every column plus access sub-permissions. */
export function rowKeys(row: ModuleRow): string[] {
  const keys = Object.values(row.cells).filter((k): k is string => Boolean(k));
  for (const s of row.subs) if (s.kind === "access") keys.push(s.key);
  return [...new Set(keys)];
}

export function rowState(row: ModuleRow, r: Rights): TriState {
  const keys = rowKeys(row);
  return tri(keys.filter((k) => on(r, k)).length, keys.length);
}

function withView(row: ModuleRow, r: Record<string, string>): Record<string, string> {
  const view = row.cells.view;
  return view ? withKeys(r, [view]) : r;
}

export function setRow(row: ModuleRow, next: boolean, r: Rights): Record<string, string> {
  return next ? withKeys(r, rowKeys(row)) : without(r, rowKeys(row));
}

export function setCell(
  row: ModuleRow,
  column: string,
  next: boolean,
  r: Rights,
): Record<string, string> {
  const key = row.cells[column];
  if (!key) return { ...r };
  if (!next) return column === "view" ? setRow(row, false, r) : without(r, [key]);
  return withView(row, withKeys(r, [key]));
}

/** On for an access sub-permission: the key is held. On for a limit: the key is held that narrowly. */
export function subOn(sub: SubPermission, r: Rights): boolean {
  return sub.kind === "access" ? on(r, sub.key) : r[sub.key] === sub.scope;
}

/** A limit can be set only while the right it narrows is on. */
export function subEnabled(sub: SubPermission, r: Rights): boolean {
  return sub.kind === "access" || on(r, sub.key);
}

export function setSub(
  row: ModuleRow,
  sub: SubPermission,
  next: boolean,
  r: Rights,
): Record<string, string> {
  if (sub.kind === "access") {
    if (!next) return without(r, [sub.key]);
    return withView(row, withKeys(r, [sub.key]));
  }
  if (!on(r, sub.key)) return { ...r };
  return { ...r, [sub.key]: next ? (sub.scope as LimitScope) : "full" };
}

export function groupState(group: ModuleGroup, r: Rights): TriState {
  const keys = group.rows.flatMap(rowKeys);
  return tri(keys.filter((k) => on(r, k)).length, keys.length);
}

export function setGroup(group: ModuleGroup, next: boolean, r: Rights): Record<string, string> {
  return group.rows.reduce<Record<string, string>>((acc, row) => setRow(row, next, acc), { ...r });
}

/** Columns a group shows: the six standard ones, then its own extra columns. */
export function groupColumns(group: ModuleGroup): string[] {
  return [
    "view",
    "create",
    "edit",
    "delete",
    "approve",
    "export",
    ...group.extraColumns.map((c) => c.id),
  ];
}

export function columnState(groups: ModuleGroup[], column: string, r: Rights): TriState {
  const keys = groups.flatMap((g) =>
    g.rows.map((row) => row.cells[column]).filter(Boolean),
  ) as string[];
  return tri(keys.filter((k) => on(r, k)).length, keys.length);
}

export function setColumn(
  groups: ModuleGroup[],
  column: string,
  next: boolean,
  r: Rights,
): Record<string, string> {
  let acc: Record<string, string> = { ...r };
  for (const g of groups) for (const row of g.rows) acc = setCell(row, column, next, acc);
  return acc;
}

// ---------------------------------------------------------------- switches

export function switchCardState(keys: string[], r: Rights): TriState {
  return tri(keys.filter((k) => on(r, k)).length, keys.length);
}

export function setKeys(keys: string[], next: boolean, r: Rights): Record<string, string> {
  return next ? withKeys(r, keys) : without(r, keys);
}

// ---------------------------------------------------------------- reports
// The master switch is two rights: "View reports" opens every report, "Download data" downloads
// every report. A role may hold one without the other (the built-in Branch Manager holds only
// "View reports"), so each shows on its own and a report cell it covers shows on and locked.

export function reportRowKeys(row: ReportRow): string[] {
  return row.export ? [row.view, row.export] : [row.view];
}

export function masterOn(r: Rights): boolean {
  return on(r, REPORT_MASTER.view) && on(r, REPORT_MASTER.export);
}

export function masterState(r: Rights): TriState {
  return tri([REPORT_MASTER.view, REPORT_MASTER.export].filter((k) => on(r, k)).length, 2);
}

/** True when a master right already gives this cell (the cell shows on and cannot change). */
export function reportCellLocked(row: ReportRow, column: "view" | "export", r: Rights): boolean {
  if (row.coveredByMaster === false) return false;
  if (column === "export" && !row.export) return false;
  return on(r, column === "view" ? REPORT_MASTER.view : REPORT_MASTER.export);
}

export function reportCellOn(row: ReportRow, column: "view" | "export", r: Rights): boolean {
  if (column === "export" && !row.export) return false;
  return reportCellLocked(row, column, r) || on(r, column === "view" ? row.view : row.export);
}

function reportCells(row: ReportRow): Array<"view" | "export"> {
  return row.export ? ["view", "export"] : ["view"];
}

export function reportRowState(row: ReportRow, r: Rights): TriState {
  const cells = reportCells(row);
  return tri(cells.filter((c) => reportCellOn(row, c, r)).length, cells.length);
}

export function reportRowLocked(row: ReportRow, r: Rights): boolean {
  return reportCells(row).every((c) => reportCellLocked(row, c, r));
}

export function setReportCell(
  row: ReportRow,
  column: "view" | "export",
  next: boolean,
  r: Rights,
): Record<string, string> {
  if (column === "view") return next ? withKeys(r, [row.view]) : without(r, reportRowKeys(row));
  if (!row.export) return { ...r };
  return next ? withKeys(r, [row.export, row.view]) : without(r, [row.export]);
}

export function setReportRow(row: ReportRow, next: boolean, r: Rights): Record<string, string> {
  return setKeys(reportRowKeys(row), next, r);
}

export function reportGroupState(group: ReportGroup, r: Rights): TriState {
  const cells = group.rows.flatMap((row) => reportCells(row).map((c) => reportCellOn(row, c, r)));
  return tri(cells.filter(Boolean).length, cells.length);
}

export function setReportGroup(
  group: ReportGroup,
  next: boolean,
  r: Rights,
): Record<string, string> {
  return setKeys(group.rows.flatMap(reportRowKeys), next, r);
}

const allReportKeys = () => REPORT_GROUPS.flatMap((g) => g.rows.flatMap(reportRowKeys));

/** On: both master rights and every report. Off: all of them off (6.3 "clears"). */
export function setMaster(next: boolean, r: Rights): Record<string, string> {
  return setKeys([REPORT_MASTER.view, REPORT_MASTER.export, ...allReportKeys()], next, r);
}

/** "View all reports" alone. Off also clears "Download all reports" (Auto-View). */
export function setMasterView(next: boolean, r: Rights): Record<string, string> {
  return next
    ? withKeys(r, [REPORT_MASTER.view])
    : without(r, [REPORT_MASTER.view, REPORT_MASTER.export]);
}

/** "Download all reports" alone. On also turns on "View all reports" (Auto-View). */
export function setMasterExport(next: boolean, r: Rights): Record<string, string> {
  return next
    ? withKeys(r, [REPORT_MASTER.export, REPORT_MASTER.view])
    : without(r, [REPORT_MASTER.export]);
}

// ---------------------------------------------------------------- summary and "New"

export function summary(r: Rights): { on: number; total: number } {
  const keys = [...new Set(catalogueKeys())];
  return { on: keys.filter((k) => on(r, k)).length, total: keys.length };
}

/** A right added to the product after the role was last saved shows "New" in its row (6.3). */
export function isNewKey(
  key: string,
  keyCreatedAt: Record<string, string>,
  roleSavedAt: string | null,
) {
  const added = keyCreatedAt[key];
  return Boolean(roleSavedAt && added && Date.parse(added) > Date.parse(roleSavedAt));
}

export function rowIsNew(row: ModuleRow, created: Record<string, string>, savedAt: string | null) {
  return rowKeys(row).some((k) => isNewKey(k, created, savedAt));
}

/** Keeps only rights the catalogue knows, with a scope it allows. Used before saving. */
export function cleanRights(r: Rights): Record<string, string> {
  const known = new Set(catalogueKeys());
  const out: Record<string, string> = {};
  for (const [k, v] of Object.entries(r)) if (known.has(k)) out[k] = v;
  return out;
}

export { MODULE_GROUPS, REPORT_GROUPS, SWITCH_CARDS };
