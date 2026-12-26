"use client";

import { useMemo, useState } from "react";
import { Badge, Toggle } from "@/core/ui";
import { t } from "@/core/i18n";
import { scopesOf, type Scope } from "@/core/permissions/catalogue";
import {
  buildGroups,
  buildReports,
  buildSettings,
  columnApplies,
  columnState,
  defOf,
  groupState,
  isNewFor,
  keysState,
  masterState,
  REPORT_COLUMNS,
  reportCellByMaster,
  reportCellOn,
  reportColumnState,
  reportGroupState,
  reportRowState,
  rowState,
  setColumn,
  setGroupFull,
  setKeys,
  setMaster,
  setReportCell,
  setReportColumn,
  setReportRow,
  setRowFull,
  setRowKey,
  setSettingCell,
  setSettingGroup,
  setSettingRow,
  SETTING_COLUMNS,
  settingCellLock,
  settingCellOn,
  settingGroupState,
  settingRowState,
  settingWired,
  switchCards,
  type ColumnId,
  type Grants,
  type GridGroup,
  type GridRow,
  type ReportCol,
  type TriState,
} from "../../role-grid";
import { permissionLabel } from "@/modules/access/permission-label";
import "./role-grid.css";

const colLabel = (c: ColumnId) =>
  c.startsWith("x:")
    ? t(`access.roleGrid.extras.${c.slice(2)}`)
    : t(`access.roleGrid.columns.${c}`);

/** A three-way switch: on, off or "Some" (standard 6.3's partly ticked state, answer 4). */
function Tri({
  state,
  onChange,
  ariaLabel,
  disabled,
}: {
  state: TriState;
  onChange: (on: boolean) => void;
  ariaLabel: string;
  disabled?: boolean;
}) {
  return (
    <Toggle
      checked={state === "on"}
      mixed={state === "some"}
      onChange={onChange}
      ariaLabel={ariaLabel}
      disabled={disabled}
      compact
    />
  );
}

function NewBadge() {
  return (
    <span className="rg-new">
      <Badge tone="info" dot={false}>
        {t("access.roleGrid.newBadge")}
      </Badge>
    </span>
  );
}

/** The scope picker beside a switched-on cell that may be given for own jobs only, etc. */
function ScopePick({
  k,
  grants,
  readOnly,
  onScope,
  label,
}: {
  k: string;
  grants: Grants;
  readOnly: boolean;
  onScope: (key: string, scope: Scope) => void;
  label: string;
}) {
  const scopes = scopesOf(k);
  if (scopes.length < 2 || !(k in grants)) return null;
  return (
    <select
      className="rg-scope"
      value={grants[k]}
      disabled={readOnly}
      aria-label={t("access.admin.roles.scopeFor", { name: label })}
      onChange={(e) => onScope(k, e.target.value as Scope)}
    >
      {scopes.map((s) => (
        <option key={s} value={s}>
          {t(`access.admin.scopes.${s}`)}
        </option>
      ))}
    </select>
  );
}

export interface RoleGridProps {
  grants: Grants;
  onChange: (next: Grants) => void;
  readOnly: boolean;
  /** When the role's access was last saved; null for a new role (nothing is "New" then). */
  savedAt: string | null;
}

/**
 * The one shared role grid (standard 6.3): module groups as cards (Full access, the standard verbs,
 * the group's own columns, Others with "More permissions"), then Other switches, then Reports.
 * Toggles only (Ibrahim's rule): a partly-on group, row or column shows "Some".
 */
export function RoleGrid({ grants, onChange, readOnly, savedAt }: RoleGridProps) {
  const groups = useMemo(() => buildGroups(), []);
  const cards = useMemo(() => switchCards(), []);
  const reportGroups = useMemo(() => buildReports(), []);
  const allReports = useMemo(() => reportGroups.flatMap((g) => g.rows), [reportGroups]);
  const settingGroups = useMemo(() => buildSettings(), []);
  const [open, setOpen] = useState<Record<string, boolean>>({});
  const [collapsed, setCollapsed] = useState<Record<string, boolean>>({});
  const isNew = (key: string) => !readOnly && isNewFor(defOf(key), savedAt);
  const onScope = (key: string, scope: Scope) => onChange({ ...grants, [key]: scope });
  const allColumns = useMemo(() => {
    const seen = new Set<ColumnId>();
    for (const g of groups) for (const c of g.columns) seen.add(c);
    return [...seen].filter((c) => !c.startsWith("x:"));
  }, [groups]);

  return (
    <div className="rg">
      {/* Grid-wide "select all" per column (standard 6.3), respecting Auto-View. */}
      <section className="rg-card" aria-labelledby="rg-all">
        <h3 id="rg-all" className="rg-card__title">
          {t("access.roleGrid.allModules")}
        </h3>
        <div className="rg-allcols">
          {allColumns.map((c) => (
            <div key={c} className="rg-allcols__cell">
              <span className="rg-allcols__label">{colLabel(c)}</span>
              <Tri
                state={columnState(groups, c, grants)}
                disabled={readOnly || !columnApplies(groups, c)}
                ariaLabel={t("access.roleGrid.selectAllEverywhere", { col: colLabel(c) })}
                onChange={(on) => onChange(setColumn(groups, c, grants, on))}
              />
            </div>
          ))}
        </div>
      </section>

      {groups.map((g) => (
        <GroupCard
          key={g.id}
          group={g}
          grants={grants}
          onChange={onChange}
          readOnly={readOnly}
          isNew={isNew}
          open={open}
          setOpen={setOpen}
          collapsed={Boolean(collapsed[g.id])}
          toggleCollapsed={() => setCollapsed((c) => ({ ...c, [g.id]: !c[g.id] }))}
          onScope={onScope}
        />
      ))}

      {/* Other switches (standard 6.3): cards after the modules, each with a three-way heading. */}
      <h3 className="rg-section">{t("access.roleGrid.switchesTitle")}</h3>
      <div className="rg-switches">
        {cards.map((c) => (
          <section key={c.id} className="rg-card" aria-labelledby={`rg-sw-${c.id}`}>
            <div className="rg-card__head">
              <h4 id={`rg-sw-${c.id}`} className="rg-card__title">
                {t(`access.roleGrid.cards.${c.id}`)}
              </h4>
              <Tri
                state={keysState(c.keys, grants)}
                disabled={readOnly}
                ariaLabel={t("access.roleGrid.allIn", {
                  name: t(`access.roleGrid.cards.${c.id}`),
                })}
                onChange={(on) => onChange(setKeys(c.keys, grants, on))}
              />
            </div>
            {c.keys.map((k) => (
              <div key={k} className="rg-switch">
                <Toggle
                  checked={k in grants}
                  disabled={readOnly}
                  label={permissionLabel(k)}
                  onChange={(on) => onChange(setKeys([k], grants, on))}
                />
                {isNew(k) ? <NewBadge /> : null}
              </div>
            ))}
          </section>
        ))}
      </div>

      {/* Reports (standard 6.3): own section, one row per report, master switch on top. */}
      <h3 className="rg-section" id="rg-reports">
        {t("access.roleGrid.reports.title")}
      </h3>
      <p className="adm-note">{t("access.roleGrid.reports.notice")}</p>
      <section className="rg-card" aria-labelledby="rg-reports">
        <Toggle
          checked={masterState(allReports, grants) === "on"}
          mixed={masterState(allReports, grants) === "some"}
          disabled={readOnly}
          label={t("access.roleGrid.reports.master")}
          hint={t("access.roleGrid.reports.masterHint")}
          onChange={(on) => onChange(setMaster(allReports, grants, on))}
        />
      </section>
      {reportGroups.map((rg) => {
        const title = t(`access.roleGrid.reports.groups.${rg.id}`);
        return (
          <section key={rg.id} className="rg-card" aria-label={title}>
            <table className="rg-table rg-table--reports">
              <caption className="rg-card__head">
                <span className="rg-card__title">{title}</span>
              </caption>
              <thead>
                <tr>
                  <th scope="col" className="rg-name">
                    {t("access.roleGrid.reports.report")}
                  </th>
                  <th scope="col">{t("access.roleGrid.columns.full")}</th>
                  {REPORT_COLUMNS.map((c) => (
                    <th key={c} scope="col">
                      {t(`access.roleGrid.reports.columns.${c}`)}
                    </th>
                  ))}
                </tr>
              </thead>
              <tbody>
                <tr className="rg-selectall">
                  <th scope="row" className="rg-name">
                    {t("access.roleGrid.selectAll")}
                  </th>
                  <td data-label={t("access.roleGrid.columns.full")}>
                    <Tri
                      state={reportGroupState(rg.rows, grants)}
                      disabled={readOnly}
                      ariaLabel={t("access.roleGrid.allIn", { name: title })}
                      onChange={(on) =>
                        onChange(rg.rows.reduce((acc, r) => setReportRow(r, acc, on), grants))
                      }
                    />
                  </td>
                  {REPORT_COLUMNS.map((c) => {
                    const applies = rg.rows.some((r) => r.cells[c]);
                    const label = t(`access.roleGrid.reports.columns.${c}`);
                    return (
                      <td key={c} data-label={label}>
                        <Tri
                          state={applies ? reportColumnState(rg.rows, c, grants) : "off"}
                          disabled={readOnly || !applies}
                          ariaLabel={t("access.roleGrid.selectAllFor", {
                            col: label,
                            group: title,
                          })}
                          onChange={(on) => onChange(setReportColumn(rg.rows, c, grants, on))}
                        />
                      </td>
                    );
                  })}
                </tr>
                {rg.rows.map((r) => {
                  const name = t(`access.roleGrid.reports.names.${r.id}`);
                  const fresh = Object.values(r.cells).some((k) => k && isNew(k));
                  return (
                    <tr key={r.id}>
                      <th scope="row" className="rg-name">
                        {name} {fresh ? <NewBadge /> : null}
                      </th>
                      <td data-label={t("access.roleGrid.columns.full")}>
                        <Tri
                          state={reportRowState(r, grants)}
                          disabled={readOnly}
                          ariaLabel={t("access.roleGrid.fullFor", { row: name })}
                          onChange={(on) => onChange(setReportRow(r, grants, on))}
                        />
                      </td>
                      {REPORT_COLUMNS.map((c: ReportCol) => {
                        const label = t(`access.roleGrid.reports.columns.${c}`);
                        const applies = Boolean(r.cells[c]);
                        const byMaster = reportCellByMaster(r, c, grants);
                        return (
                          <td
                            key={c}
                            data-label={label}
                            data-na={applies ? undefined : "true"}
                            title={
                              !applies
                                ? t("access.roleGrid.notApplicable")
                                : byMaster
                                  ? t("access.roleGrid.reports.byMaster")
                                  : undefined
                            }
                          >
                            <Toggle
                              checked={applies && reportCellOn(r, c, grants)}
                              disabled={readOnly || !applies || byMaster}
                              ariaLabel={
                                byMaster
                                  ? `${t("access.roleGrid.cellFor", { col: label, row: name })} (${t("access.roleGrid.reports.byMaster")})`
                                  : applies
                                    ? t("access.roleGrid.cellFor", { col: label, row: name })
                                    : `${t("access.roleGrid.cellFor", { col: label, row: name })} (${t("access.roleGrid.notApplicable")})`
                              }
                              onChange={(on) => onChange(setReportCell(r, grants, c, on))}
                              compact
                            />
                          </td>
                        );
                      })}
                    </tr>
                  );
                })}
              </tbody>
            </table>
          </section>
        );
      })}

      {/* Settings (standard 6.1 §8.6): every Settings screen as a row, View / Create-Edit / Delete. */}
      <h3 className="rg-section" id="rg-settings">
        {t("access.roleGrid.settings.title")}
      </h3>
      <p className="adm-note">{t("access.roleGrid.settings.notice")}</p>
      {settingGroups.map((sg) => {
        const title = `${t(`settings.screens6.heads.${sg.head}`)}: ${t(`settings.screens6.groups.${sg.id}`)}`;
        const wiredRows = sg.rows.filter(settingWired);
        return (
          <section key={sg.id} className="rg-card" aria-label={title}>
            <table className="rg-table rg-table--settings">
              <caption className="rg-card__head">
                <span className="rg-card__title">{title}</span>
              </caption>
              <thead>
                <tr>
                  <th scope="col" className="rg-name">
                    {t("access.roleGrid.settings.screen")}
                  </th>
                  <th scope="col">{t("access.roleGrid.columns.full")}</th>
                  {SETTING_COLUMNS.map((c) => (
                    <th key={c} scope="col">
                      {t(`access.roleGrid.settings.columns.${c}`)}
                    </th>
                  ))}
                </tr>
              </thead>
              <tbody>
                {wiredRows.length > 1 ? (
                  <tr className="rg-selectall">
                    <th scope="row" className="rg-name">
                      {t("access.roleGrid.selectAll")}
                    </th>
                    <td data-label={t("access.roleGrid.columns.full")}>
                      <Tri
                        state={settingGroupState(sg.rows, grants)}
                        disabled={readOnly}
                        ariaLabel={t("access.roleGrid.allIn", { name: title })}
                        onChange={(on) => onChange(setSettingGroup(sg.rows, grants, on))}
                      />
                    </td>
                    {SETTING_COLUMNS.map((c) => (
                      <td key={c} data-label={t(`access.roleGrid.settings.columns.${c}`)} />
                    ))}
                  </tr>
                ) : null}
                {sg.rows.map((r) => {
                  const name = t(`settings.screens6.names.${r.navId}`);
                  const fresh = Object.values(r.cells).some((k) => k && isNew(k));
                  const rowLocked = !settingWired(r) || Boolean(r.legacy && r.legacy in grants);
                  return (
                    <tr key={r.id}>
                      <th scope="row" className="rg-name">
                        {name} {fresh ? <NewBadge /> : null}
                      </th>
                      <td data-label={t("access.roleGrid.columns.full")}>
                        <Tri
                          state={settingRowState(r, grants)}
                          disabled={readOnly || rowLocked}
                          ariaLabel={t("access.roleGrid.fullFor", { row: name })}
                          onChange={(on) => onChange(setSettingRow(r, grants, on))}
                        />
                      </td>
                      {SETTING_COLUMNS.map((c) => {
                        const label = t(`access.roleGrid.settings.columns.${c}`);
                        const lock = settingCellLock(r, c, grants);
                        const why =
                          lock === "na"
                            ? t("access.roleGrid.notApplicable")
                            : lock === "owner"
                              ? t("access.roleGrid.settings.ownerOnly")
                              : lock === "legacy"
                                ? t("access.roleGrid.settings.givenBy", {
                                    name: permissionLabel(r.legacy ?? ""),
                                  })
                                : undefined;
                        const cellName = t("access.roleGrid.cellFor", { col: label, row: name });
                        return (
                          <td
                            key={c}
                            data-label={label}
                            data-na={lock === "na" ? "true" : undefined}
                            title={why}
                          >
                            <Toggle
                              checked={settingCellOn(r, c, grants)}
                              disabled={readOnly || Boolean(lock)}
                              ariaLabel={why ? `${cellName} (${why})` : cellName}
                              onChange={(on) => onChange(setSettingCell(r, grants, c, on))}
                              compact
                            />
                          </td>
                        );
                      })}
                    </tr>
                  );
                })}
              </tbody>
            </table>
          </section>
        );
      })}
    </div>
  );
}

function GroupCard({
  group: g,
  grants,
  onChange,
  readOnly,
  isNew,
  open,
  setOpen,
  collapsed,
  toggleCollapsed,
  onScope,
}: {
  group: GridGroup;
  grants: Grants;
  onChange: (next: Grants) => void;
  readOnly: boolean;
  isNew: (key: string) => boolean;
  open: Record<string, boolean>;
  setOpen: (f: (o: Record<string, boolean>) => Record<string, boolean>) => void;
  collapsed: boolean;
  toggleCollapsed: () => void;
  onScope: (key: string, scope: Scope) => void;
}) {
  const title = t(`access.roleGrid.groups.${g.id}`);
  const bodyId = `rg-body-${g.id}`;
  return (
    <section className="rg-card" aria-labelledby={`rg-g-${g.id}`}>
      <div className="rg-card__head">
        <Tri
          state={groupState(g, grants)}
          disabled={readOnly}
          ariaLabel={t("access.roleGrid.allIn", { name: title })}
          onChange={(on) => onChange(setGroupFull(g, grants, on))}
        />
        <h3 id={`rg-g-${g.id}`} className="rg-card__title">
          {title}
        </h3>
        <button
          type="button"
          className="rg-link hd-focusable"
          aria-expanded={!collapsed}
          aria-controls={bodyId}
          onClick={toggleCollapsed}
        >
          {collapsed ? t("access.roleGrid.expand") : t("access.roleGrid.collapse")}
        </button>
      </div>
      {collapsed ? null : (
        <table className="rg-table" id={bodyId}>
          <thead>
            <tr>
              <th scope="col" className="rg-name">
                {t("access.roleGrid.module")}
              </th>
              <th scope="col">{t("access.roleGrid.columns.full")}</th>
              {g.columns.map((c) => (
                <th key={c} scope="col">
                  {colLabel(c)}
                </th>
              ))}
              <th scope="col">{t("access.roleGrid.columns.others")}</th>
            </tr>
          </thead>
          <tbody>
            <tr className="rg-selectall">
              <th scope="row" className="rg-name">
                {t("access.roleGrid.selectAll")}
              </th>
              {/* The group's Full access is the switch in the card heading. */}
              <td data-empty="true" />
              {g.columns.map((c) => {
                const applies = columnApplies([g], c);
                return (
                  <td key={c} data-label={colLabel(c)} data-na={applies ? undefined : "true"}>
                    <Tri
                      state={applies ? columnState([g], c, grants) : "off"}
                      disabled={readOnly || !applies}
                      ariaLabel={t("access.roleGrid.selectAllFor", {
                        col: colLabel(c),
                        group: title,
                      })}
                      onChange={(on) => onChange(setColumn([g], c, grants, on))}
                    />
                  </td>
                );
              })}
              <td data-empty="true" />
            </tr>
            {g.rows.map((r) => (
              <Row
                key={r.id}
                row={r}
                columns={g.columns}
                grants={grants}
                onChange={onChange}
                readOnly={readOnly}
                isNew={isNew}
                open={Boolean(open[r.id])}
                toggleOpen={() => setOpen((o) => ({ ...o, [r.id]: !o[r.id] }))}
                onScope={onScope}
              />
            ))}
          </tbody>
        </table>
      )}
    </section>
  );
}

function Row({
  row: r,
  columns,
  grants,
  onChange,
  readOnly,
  isNew,
  open,
  toggleOpen,
  onScope,
}: {
  row: GridRow;
  columns: ColumnId[];
  grants: Grants;
  onChange: (next: Grants) => void;
  readOnly: boolean;
  isNew: (key: string) => boolean;
  open: boolean;
  toggleOpen: () => void;
  onScope: (key: string, scope: Scope) => void;
}) {
  const name = t(`access.roleGrid.rows.${r.id}`);
  const subs = [...r.access, ...r.limits];
  const fresh = [...Object.values(r.cells), ...subs].some((k) => k && isNew(k));
  const subsId = `rg-subs-${r.id}`;
  return (
    <>
      <tr>
        <th scope="row" className="rg-name">
          {name} {fresh ? <NewBadge /> : null}
        </th>
        <td data-label={t("access.roleGrid.columns.full")}>
          <Tri
            state={rowState(r, grants)}
            disabled={readOnly}
            ariaLabel={t("access.roleGrid.fullFor", { row: name })}
            onChange={(on) => onChange(setRowFull(r, grants, on))}
          />
        </td>
        {columns.map((c) => {
          const k = r.cells[c];
          const label = colLabel(c);
          if (!k)
            return (
              <td
                key={c}
                data-label={label}
                data-na="true"
                title={t("access.roleGrid.notApplicable")}
              >
                <Toggle
                  checked={false}
                  disabled
                  onChange={() => {}}
                  ariaLabel={`${t("access.roleGrid.cellFor", { col: label, row: name })} (${t("access.roleGrid.notApplicable")})`}
                  compact
                />
              </td>
            );
          return (
            <td key={c} data-label={label} title={permissionLabel(k)}>
              <div className="rg-cell">
                <Toggle
                  checked={k in grants}
                  disabled={readOnly}
                  ariaLabel={`${t("access.roleGrid.cellFor", { col: label, row: name })}: ${permissionLabel(k)}`}
                  onChange={(on) => onChange(setRowKey(r, grants, k, on))}
                  compact
                />
                <ScopePick
                  k={k}
                  grants={grants}
                  readOnly={readOnly}
                  onScope={onScope}
                  label={permissionLabel(k)}
                />
              </div>
            </td>
          );
        })}
        <td
          data-label={t("access.roleGrid.columns.others")}
          data-empty={subs.length ? undefined : "true"}
        >
          {subs.length ? (
            <button
              type="button"
              className="rg-link hd-focusable"
              aria-expanded={open}
              aria-controls={subsId}
              onClick={toggleOpen}
            >
              {open
                ? t("access.roleGrid.lessPermissions")
                : t("access.roleGrid.morePermissions", {
                    on: subs.filter((k) => k in grants).length,
                    total: subs.length,
                  })}
            </button>
          ) : null}
        </td>
      </tr>
      {open && subs.length ? (
        <tr className="rg-subrow">
          <td colSpan={columns.length + 3} id={subsId}>
            <div
              className="rg-subs"
              role="group"
              aria-label={t("access.roleGrid.moreFor", { row: name })}
            >
              {subs.map((k) => (
                <div key={k} className="rg-sub">
                  <Toggle
                    checked={k in grants}
                    disabled={readOnly}
                    label={permissionLabel(k)}
                    hint={r.limits.includes(k) ? t("access.roleGrid.limitHint") : undefined}
                    onChange={(on) => onChange(setRowKey(r, grants, k, on))}
                  />
                  <ScopePick
                    k={k}
                    grants={grants}
                    readOnly={readOnly}
                    onScope={onScope}
                    label={permissionLabel(k)}
                  />
                  {isNew(k) ? <NewBadge /> : null}
                </div>
              ))}
            </div>
          </td>
        </tr>
      ) : null}
    </>
  );
}
