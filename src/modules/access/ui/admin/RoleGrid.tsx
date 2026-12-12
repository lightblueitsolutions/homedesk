"use client";

import { useState } from "react";
import { Badge, Toggle } from "@/core/ui";
import { t } from "@/core/i18n";
import {
  MODULE_GROUPS,
  REPORT_GROUPS,
  REPORT_MASTER,
  STANDARD_COLUMNS,
  SWITCH_CARDS,
  type ModuleGroup,
  type ModuleRow,
  type ReportGroup,
  type SubPermission,
} from "@/core/permissions/catalogue";
import {
  columnState,
  groupColumns,
  groupState,
  isNewKey,
  masterState,
  reportCellLocked,
  reportCellOn,
  reportGroupState,
  reportRowLocked,
  reportRowState,
  rowIsNew,
  rowState,
  setCell,
  setColumn,
  setGroup,
  setKeys,
  setMaster,
  setMasterExport,
  setMasterView,
  setReportCell,
  setReportGroup,
  setReportRow,
  setRow,
  setSub,
  subEnabled,
  subOn,
  switchCardState,
  type Rights,
  type TriState,
} from "../../role-grid";
import { permissionLabel } from "./permission-label";
import "./role-grid.css";

type Change = (next: Record<string, string>) => void;

export interface RoleGridProps {
  rights: Rights;
  onChange: Change;
  readOnly?: boolean;
  /** When each right was added to HomeDesk, and when the role was last saved ("New" badges). */
  keyAddedAt: Record<string, string>;
  savedAt: string | null;
}

const colLabel = (c: string) => t(`roles.columns.${c}`);
const limitLabel = (s: SubPermission) =>
  s.kind === "limit" ? t(`roles.limits.${s.key.replace(".", "_")}__${s.scope}`) : s.key;

function Tri({
  state,
  onChange,
  ariaLabel,
  disabled,
  compact = true,
}: {
  state: TriState;
  onChange: (next: boolean) => void;
  ariaLabel: string;
  disabled?: boolean;
  compact?: boolean;
}) {
  return (
    <Toggle
      checked={state === "on"}
      mixed={state === "some"}
      onChange={onChange}
      ariaLabel={ariaLabel}
      disabled={disabled}
      compact={compact}
    />
  );
}

/** A cell that does not apply to this row: shown, switched off and disabled (6.3). */
function NotApplicable({ label }: { label: string }) {
  return (
    <Toggle
      checked={false}
      onChange={() => undefined}
      disabled
      compact
      ariaLabel={`${label}: ${t("roles.grid.notApplicable")}`}
    />
  );
}

function Cell({ label, children }: { label: string; children: React.ReactNode }) {
  return (
    <div role="cell" className="rg-cell" data-label={label}>
      {children}
    </div>
  );
}

function ModuleRowView({
  group,
  row,
  rights,
  onChange,
  readOnly,
  keyAddedAt,
  savedAt,
}: {
  group: ModuleGroup;
  row: ModuleRow;
} & RoleGridProps) {
  const [open, setOpen] = useState(false);
  const name = t(`roles.rows.${row.id}`);
  const access = row.subs.filter((s) => s.kind === "access");
  const limits = row.subs.filter((s) => s.kind === "limit");
  const panelId = `rg-more-${row.id}`;
  return (
    <>
      <div role="row" className="rg-row">
        <div role="rowheader" className="rg-cell rg-cell--name">
          <span>{name}</span>
          {rowIsNew(row, keyAddedAt, savedAt) ? (
            <span title={t("roles.grid.newHint")}>
              <Badge tone="info">{t("roles.grid.new")}</Badge>
            </span>
          ) : null}
        </div>
        <Cell label={colLabel("full")}>
          <Tri
            state={rowState(row, rights)}
            disabled={readOnly}
            ariaLabel={t("roles.grid.rowFull", { row: name })}
            onChange={(next) => onChange(setRow(row, next, rights))}
          />
        </Cell>
        {groupColumns(group).map((c) => {
          const key = row.cells[c];
          return (
            <Cell key={c} label={colLabel(c)}>
              {key ? (
                <Toggle
                  compact
                  checked={rights[key] !== undefined}
                  disabled={readOnly}
                  ariaLabel={t("roles.grid.cell", { row: name, right: permissionLabel(key) })}
                  onChange={(next) => onChange(setCell(row, c, next, rights))}
                />
              ) : (
                <NotApplicable label={`${name}, ${colLabel(c)}`} />
              )}
            </Cell>
          );
        })}
        <Cell label={colLabel("others")}>
          {row.subs.length > 0 ? (
            <button
              type="button"
              className="rg-more hd-focusable"
              aria-expanded={open}
              aria-controls={panelId}
              aria-label={t("roles.grid.moreFor", { row: name })}
              onClick={() => setOpen((o) => !o)}
            >
              {t("roles.grid.moreCount", { count: row.subs.length })}
            </button>
          ) : null}
        </Cell>
      </div>
      {open ? (
        <div role="row" className="rg-row rg-row--more" id={panelId}>
          <div role="cell" className="rg-more-panel">
            {access.map((s) => (
              <Toggle
                key={s.key}
                id={`rg-sub-${s.key}`}
                label={permissionLabel(s.key)}
                hint={isNewKey(s.key, keyAddedAt, savedAt) ? t("roles.grid.newHint") : undefined}
                checked={subOn(s, rights)}
                disabled={readOnly}
                onChange={(next) => onChange(setSub(row, s, next, rights))}
              />
            ))}
            {limits.length > 0 ? (
              <div className="rg-limits">
                <p className="rg-limits__title">{t("roles.grid.limits")}</p>
                <p className="rg-limits__hint">{t("roles.grid.limitsHint")}</p>
                {limits.map((s) => (
                  <Toggle
                    key={`${s.key}-${s.kind === "limit" ? s.scope : ""}`}
                    label={limitLabel(s)}
                    checked={subOn(s, rights)}
                    disabled={readOnly || !subEnabled(s, rights)}
                    onChange={(next) => onChange(setSub(row, s, next, rights))}
                  />
                ))}
              </div>
            ) : null}
          </div>
        </div>
      ) : null}
    </>
  );
}

function GroupCard({ group, ...p }: { group: ModuleGroup } & RoleGridProps) {
  const [collapsed, setCollapsed] = useState(false);
  const name = t(`roles.groups.${group.id}`);
  const cols = groupColumns(group);
  const tableId = `rg-group-${group.id}`;
  return (
    <section className="rg-card" aria-label={name}>
      <div className="rg-card__head">
        <button
          type="button"
          className="rg-card__toggle hd-focusable"
          aria-expanded={!collapsed}
          aria-controls={tableId}
          aria-label={
            collapsed
              ? t("roles.grid.expand", { group: name })
              : t("roles.grid.collapse", { group: name })
          }
          onClick={() => setCollapsed((c) => !c)}
        >
          <span className="rg-card__chev" aria-hidden="true" data-open={!collapsed} />
          <span className="rg-card__title">{name}</span>
        </button>
        <Tri
          compact={false}
          state={groupState(group, p.rights)}
          disabled={p.readOnly}
          ariaLabel={t("roles.grid.groupSwitch", { group: name })}
          onChange={(next) => p.onChange(setGroup(group, next, p.rights))}
        />
      </div>
      {collapsed ? null : (
        <div
          role="table"
          id={tableId}
          aria-label={name}
          className="rg-table"
          data-cols={cols.length}
        >
          <div role="row" className="rg-row rg-row--head">
            <div role="columnheader" className="rg-cell rg-cell--name">
              {colLabel("module")}
            </div>
            <div role="columnheader" className="rg-cell">
              {colLabel("full")}
            </div>
            {cols.map((c) => (
              <div key={c} role="columnheader" className="rg-cell">
                {colLabel(c)}
              </div>
            ))}
            <div role="columnheader" className="rg-cell">
              {colLabel("others")}
            </div>
          </div>
          <div role="row" className="rg-row rg-row--all">
            <div role="rowheader" className="rg-cell rg-cell--name">
              {t("roles.grid.selectAll")}
            </div>
            <Cell label={colLabel("full")}>
              <span />
            </Cell>
            {cols.map((c) => {
              const applies = group.rows.some((r) => r.cells[c]);
              return (
                <Cell key={c} label={colLabel(c)}>
                  {applies ? (
                    <Tri
                      state={columnState([group], c, p.rights)}
                      disabled={p.readOnly}
                      ariaLabel={`${name}: ${t("roles.grid.selectAllFor", { column: colLabel(c) })}`}
                      onChange={(next) => p.onChange(setColumn([group], c, next, p.rights))}
                    />
                  ) : (
                    <NotApplicable label={`${name}, ${colLabel(c)}`} />
                  )}
                </Cell>
              );
            })}
            <Cell label={colLabel("others")}>
              <span />
            </Cell>
          </div>
          {group.rows.map((row) => (
            <ModuleRowView key={row.id} group={group} row={row} {...p} />
          ))}
        </div>
      )}
    </section>
  );
}

function AllModulesCard(p: RoleGridProps) {
  return (
    <section className="rg-card rg-card--all" aria-label={t("roles.grid.allModules")}>
      <div className="rg-card__head">
        <div>
          <p className="rg-card__title">{t("roles.grid.allModules")}</p>
          <p className="rg-muted">{t("roles.grid.allModulesHint")}</p>
        </div>
      </div>
      <div className="rg-all">
        {STANDARD_COLUMNS.map((c) => (
          <div key={c} className="rg-all__item">
            <span>{colLabel(c)}</span>
            <Tri
              state={columnState(MODULE_GROUPS, c, p.rights)}
              disabled={p.readOnly}
              ariaLabel={`${t("roles.grid.allModules")}: ${t("roles.grid.selectAllFor", { column: colLabel(c) })}`}
              onChange={(next) => p.onChange(setColumn(MODULE_GROUPS, c, next, p.rights))}
            />
          </div>
        ))}
      </div>
    </section>
  );
}

function SwitchCards(p: RoleGridProps) {
  return (
    <div className="app-stack">
      <h3 className="rg-section-title">{t("roles.switches.title")}</h3>
      {SWITCH_CARDS.map((card) => {
        const name = t(`roles.switches.${card.id}`);
        return (
          <section key={card.id} className="rg-card" aria-label={name}>
            <div className="rg-card__head">
              <p className="rg-card__title">{name}</p>
              <Tri
                compact={false}
                state={switchCardState(card.keys, p.rights)}
                disabled={p.readOnly}
                ariaLabel={t("roles.switches.cardSwitch", { card: name })}
                onChange={(next) => p.onChange(setKeys(card.keys, next, p.rights))}
              />
            </div>
            <div className="rg-switches">
              {card.keys.map((k) => (
                <Toggle
                  key={k}
                  label={permissionLabel(k)}
                  hint={isNewKey(k, p.keyAddedAt, p.savedAt) ? t("roles.grid.newHint") : undefined}
                  checked={p.rights[k] !== undefined}
                  disabled={p.readOnly}
                  onChange={(next) => p.onChange(setKeys([k], next, p.rights))}
                />
              ))}
            </div>
          </section>
        );
      })}
    </div>
  );
}

function ReportGroupCard({ group, ...p }: { group: ReportGroup } & RoleGridProps) {
  const name = t(`roles.reports.groups.${group.id}`);
  const ro = Boolean(p.readOnly);
  const anyExport = group.rows.some((r) => r.export);
  return (
    <section className="rg-card" aria-label={name}>
      <div className="rg-card__head">
        <p className="rg-card__title">{name}</p>
        <Tri
          compact={false}
          state={reportGroupState(group, p.rights)}
          disabled={ro || group.rows.every((r) => reportRowLocked(r, p.rights))}
          ariaLabel={t("roles.grid.groupSwitch", { group: name })}
          onChange={(next) => p.onChange(setReportGroup(group, next, p.rights))}
        />
      </div>
      <div role="table" aria-label={name} className="rg-table rg-table--reports">
        <div role="row" className="rg-row rg-row--head">
          <div role="columnheader" className="rg-cell rg-cell--name">
            {t("roles.reports.title")}
          </div>
          {(["full", "view", "export", "schedule", "share"] as const).map((c) => (
            <div key={c} role="columnheader" className="rg-cell">
              {colLabel(c)}
            </div>
          ))}
        </div>
        <div role="row" className="rg-row rg-row--all">
          <div role="rowheader" className="rg-cell rg-cell--name">
            {t("roles.grid.selectAll")}
          </div>
          <Cell label={colLabel("full")}>
            <span />
          </Cell>
          {(["view", "export"] as const).map((c) => {
            const rows = group.rows.filter((r) => c === "view" || r.export);
            const count = rows.filter((r) => reportCellOn(r, c, p.rights)).length;
            const state: TriState = count === 0 ? "off" : count === rows.length ? "on" : "some";
            return (
              <Cell key={c} label={colLabel(c)}>
                {c === "export" && !anyExport ? (
                  <NotApplicable label={`${name}, ${colLabel(c)}`} />
                ) : (
                  <Tri
                    state={state}
                    disabled={ro || rows.every((r) => reportCellLocked(r, c, p.rights))}
                    ariaLabel={`${name}: ${t("roles.grid.selectAllFor", { column: colLabel(c) })}`}
                    onChange={(next) =>
                      p.onChange(
                        rows.reduce<Record<string, string>>(
                          (acc, r) => setReportCell(r, c, next, acc),
                          { ...p.rights },
                        ),
                      )
                    }
                  />
                )}
              </Cell>
            );
          })}
          <Cell label={colLabel("schedule")}>
            <NotApplicable label={`${name}, ${colLabel("schedule")}`} />
          </Cell>
          <Cell label={colLabel("share")}>
            <NotApplicable label={`${name}, ${colLabel("share")}`} />
          </Cell>
        </div>
        {group.rows.map((r) => {
          const rowName = t(`roles.reports.rows.${r.id}`);
          const isNew = [r.view, r.export].some(
            (k) => k !== undefined && isNewKey(k, p.keyAddedAt, p.savedAt),
          );
          return (
            <div key={r.id} role="row" className="rg-row">
              <div role="rowheader" className="rg-cell rg-cell--name">
                <span>{rowName}</span>
                {isNew ? (
                  <span title={t("roles.grid.newHint")}>
                    <Badge tone="info">{t("roles.grid.new")}</Badge>
                  </span>
                ) : null}
              </div>
              <Cell label={colLabel("full")}>
                <Tri
                  state={reportRowState(r, p.rights)}
                  disabled={ro || reportRowLocked(r, p.rights)}
                  ariaLabel={t("roles.grid.rowFull", { row: rowName })}
                  onChange={(next) => p.onChange(setReportRow(r, next, p.rights))}
                />
              </Cell>
              <Cell label={colLabel("view")}>
                <Toggle
                  compact
                  checked={reportCellOn(r, "view", p.rights)}
                  disabled={ro || reportCellLocked(r, "view", p.rights)}
                  ariaLabel={t("roles.grid.cell", { row: rowName, right: colLabel("view") })}
                  onChange={(next) => p.onChange(setReportCell(r, "view", next, p.rights))}
                />
              </Cell>
              <Cell label={colLabel("export")}>
                {r.export ? (
                  <Toggle
                    compact
                    checked={reportCellOn(r, "export", p.rights)}
                    disabled={ro || reportCellLocked(r, "export", p.rights)}
                    ariaLabel={t("roles.grid.cell", { row: rowName, right: colLabel("export") })}
                    onChange={(next) => p.onChange(setReportCell(r, "export", next, p.rights))}
                  />
                ) : (
                  <NotApplicable label={`${rowName}, ${colLabel("export")}`} />
                )}
              </Cell>
              <Cell label={colLabel("schedule")}>
                <NotApplicable label={`${rowName}, ${colLabel("schedule")}`} />
              </Cell>
              <Cell label={colLabel("share")}>
                <NotApplicable label={`${rowName}, ${colLabel("share")}`} />
              </Cell>
            </div>
          );
        })}
      </div>
    </section>
  );
}

function ReportsSection(p: RoleGridProps) {
  const state = masterState(p.rights);
  return (
    <div className="app-stack">
      <h3 className="rg-section-title">{t("roles.reports.title")}</h3>
      <p className="rg-notice">{t("roles.reports.notice")}</p>
      <section className="rg-card" aria-label={t("roles.reports.master")}>
        <div className="rg-card__head">
          <div>
            <p className="rg-card__title">{t("roles.reports.master")}</p>
            <p className="rg-muted">{t("roles.reports.masterHint")}</p>
          </div>
          <Tri
            compact={false}
            state={state}
            disabled={p.readOnly}
            ariaLabel={t("roles.reports.master")}
            onChange={(next) => p.onChange(setMaster(next, p.rights))}
          />
        </div>
        <div className="rg-switches">
          <Toggle
            label={t("roles.reports.masterView")}
            checked={p.rights[REPORT_MASTER.view] !== undefined}
            disabled={p.readOnly}
            onChange={(next) => p.onChange(setMasterView(next, p.rights))}
          />
          <Toggle
            label={t("roles.reports.masterExport")}
            checked={p.rights[REPORT_MASTER.export] !== undefined}
            disabled={p.readOnly}
            onChange={(next) => p.onChange(setMasterExport(next, p.rights))}
          />
        </div>
      </section>
      {state !== "off" ? <p className="rg-muted">{t("roles.reports.masterOnNote")}</p> : null}
      {REPORT_GROUPS.map((g) => (
        <ReportGroupCard key={g.id} group={g} {...p} />
      ))}
    </div>
  );
}

/**
 * The role grid (SaaS standard 6.3), the one shared component for creating, editing, copying and
 * viewing a role. Toggles only (Ibrahim's rule; the standard's checkboxes become switches, and the
 * partial state is a half-slid switch reading "Some"). Rules live in role-grid.ts.
 */
export function RoleGrid(p: RoleGridProps) {
  return (
    <div className="app-stack rg">
      <p className="rg-muted">{t("roles.grid.hint")}</p>
      <AllModulesCard {...p} />
      {MODULE_GROUPS.map((g) => (
        <GroupCard key={g.id} group={g} {...p} />
      ))}
      <SwitchCards {...p} />
      <ReportsSection {...p} />
    </div>
  );
}
