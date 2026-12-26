"use client";

import { PhoneInput } from "@/core/phone/PhoneInput";
import { useEffect, useMemo, useState, type ReactNode } from "react";
import Link from "next/link";
import { t } from "@/core/i18n";
import {
  ActionButton,
  Button,
  Card,
  DataTable,
  Dialog,
  Field,
  Icon,
  Input,
  PageHeader,
  SavedSignal,
  Select,
  Toggle,
  ToggleList,
  type Column,
} from "@/core/ui";
import {
  listLinks,
  listOfferingBranches,
  saveLinks,
  type LinkTable,
  type Row,
  type SettingsTable,
} from "../data/repository";
import type { BranchLink, Branch, Workspace } from "../types";
import { saveError, useRows } from "./useRows";
import { useSettingsRepository } from "./SettingsProvider";
import { WorkspacePicker } from "./WorkspacePicker";
import { useUndo } from "@/core/ui/undo";
import { useMayChange } from "@/core/ui/may-change";
import "./settings.css";

export type FieldKind = "text" | "tel" | "longtext" | "select" | "toggle" | "lines";

export interface FieldDef {
  key: string;
  labelKey: string;
  kind: FieldKind;
  required?: boolean;
  maxLength?: number;
  hintKey?: string;
  options?: Array<{ value: string; label: string }>;
  /** Options read from another table of the same workspace (value = id, label = name). */
  optionsFrom?: { table: SettingsTable; emptyLabelKey: string; hideTags?: string[] };
  /** Only shown when this returns true for the current form values. */
  showIf?: (values: Values) => boolean;
  /** Cannot be changed after the row is created. */
  lockedOnEdit?: boolean;
}

export type Values = Record<string, unknown>;

export interface ListConfig {
  /** Language keys. */
  titleKey: string;
  breadcrumbKey: string;
  addKey: string;
  emptyKey: string;
  table: SettingsTable;
  /** "workspace": a workspace picker above the list and a workspace_id on each row. */
  scope: "workspace" | "tenant";
  columns: Array<{ key: string; headerKey: string; render?: (row: Row) => ReactNode }>;
  fields: FieldDef[];
  /** Starting values for a new row. */
  defaults: Values;
  /** The switch that turns a row off instead of deleting it. */
  activeKey?: string;
  /** Toggle list of branches saved alongside the row. */
  links?: {
    table: LinkTable;
    labelKey: string;
    /**
     * Given when the row only works in branches that offer its workspace: only those are listed
     * and saved, and this text shows when there is none (DL-5939).
     */
    noneOfferedKey?: string;
  };
  /** Returns a language key for a problem, or null. */
  validate?: (values: Values, rows: Row[], editing: Row | null) => string | null;
  /** Leaves a row out of the list, such as one of a feature that is off. */
  isRowShown?: (row: Row) => boolean;
  /** Shown when adding is not allowed (a limit is reached). */
  addBlocked?: (rows: Row[]) => string | null;
  /** Turn form values into the row to save. */
  toRow?: (values: Values) => Record<string, unknown>;
  /** Turn a row into form values. */
  fromRow?: (row: Row) => Values;
}

const linesToArray = (v: unknown) =>
  String(v ?? "")
    .split("\n")
    .map((s) => s.trim())
    .filter(Boolean);

export function ListScreen({
  config,
  phoneCode = "",
  tabs,
}: {
  config: ListConfig;
  phoneCode?: string;
  /** Tabs on the header's bottom rule (Template Master's Type filter, standard 6.1 §8.8). */
  tabs?: ReactNode;
}) {
  const repo = useSettingsRepository();
  const mayChange = useMayChange();
  const workspaces = useRows<Workspace>("workspaces");
  const branches = useRows<Branch>("branches");
  const [picked, setWorkspaceId] = useState("");
  const activeWorkspaces = useMemo(
    () => workspaces.rows.filter((w) => w.is_active),
    [workspaces.rows],
  );
  const workspaceId = config.scope === "workspace" ? picked || activeWorkspaces[0]?.id || "" : "";

  const filter = config.scope === "workspace" ? { workspace_id: workspaceId } : undefined;
  const { rows, loading, error, reload } = useRows<Row>(
    config.table,
    workspaceId || config.scope === "tenant" ? filter : { workspace_id: "none" },
  );
  const [links, setLinks] = useState<BranchLink[]>([]);
  const [editing, setEditing] = useState<Row | null>(null);
  const [open, setOpen] = useState(false);
  const [values, setValues] = useState<Values>({});
  const [branchOn, setBranchOn] = useState<Record<string, boolean>>({});
  const [problem, setProblem] = useState<string | null>(null);
  const [busy, setBusy] = useState(false);
  const [saved, setSaved] = useState(false);

  const [linksTick, setLinksTick] = useState(0);
  const linkTable = config.links?.table;
  const onlyOffered = Boolean(config.links?.noneOfferedKey);
  // Kept with its workspace, so another workspace's branches are never shown for this one.
  const [offered, setOffered] = useState<{ workspaceId: string; ids: Set<string> } | null>(null);
  const [linksFailed, setLinksFailed] = useState(false);
  useEffect(() => {
    if (!onlyOffered || !workspaceId) return;
    let current = true;
    listOfferingBranches(repo, workspaceId)
      .then((ids) => current && setOffered({ workspaceId, ids }))
      .catch(() => current && setLinksFailed(true));
    return () => {
      current = false;
    };
  }, [repo, onlyOffered, workspaceId]);
  useEffect(() => {
    if (!linkTable) return;
    let current = true;
    listLinks(repo, linkTable)
      .then((l) => {
        if (!current) return;
        setLinks(l);
        setLinksFailed(false);
      })
      .catch(() => current && setLinksFailed(true));
    return () => {
      current = false;
    };
  }, [repo, linkTable, rows.length, linksTick]);

  const [dyn, setDyn] = useState<Record<string, Array<{ value: string; label: string }>>>({});
  useEffect(() => {
    const defs = config.fields.filter((f) => f.optionsFrom);
    if (!defs.length || !workspaceId) return;
    void (async () => {
      const next: Record<string, Array<{ value: string; label: string }>> = {};
      for (const f of defs) {
        const from = f.optionsFrom!;
        const list = await repo.list<Row>(from.table, { workspace_id: workspaceId });
        next[f.key] = [
          { value: "", label: t(from.emptyLabelKey) },
          ...list
            .filter((r) => !from.hideTags?.includes(String(r.tag)) && !r.is_hidden)
            .sort((a, b) => Number(a.sort_order) - Number(b.sort_order))
            .map((r) => ({ value: r.id, label: String(r.name) })),
        ];
      }
      setDyn(next);
    })();
  }, [config.fields, workspaceId, repo]);

  const noWorkspace = config.scope === "workspace" && !workspaceId;
  // Until the offering branches are known none is listed or saved: a new row then gets its
  // branches from the database, and an old one keeps what it has.
  const offeredHere = offered?.workspaceId === workspaceId ? offered.ids : null;
  const activeBranches = branches.rows.filter(
    (b) => b.is_active && (!onlyOffered || Boolean(offeredHere?.has(b.id))),
  );
  /** What the person chose in the open form; else what is saved, and on for a new row. */
  const branchIsOn = (branchId: string): boolean =>
    branchOn[branchId] ??
    (editing
      ? links.some((l) => l.owner_id === editing.id && l.branch_id === branchId && l.is_enabled)
      : true);
  const blocked = config.addBlocked?.(rows) ?? null;

  const openForm = (row: Row | null) => {
    setEditing(row);
    setProblem(null);
    setSaved(false);
    const base = row ? (config.fromRow ? config.fromRow(row) : { ...row }) : { ...config.defaults };
    setValues(base);
    setBranchOn({});
    setOpen(true);
  };

  const save = async () => {
    if (busy) return;
    for (const f of config.fields) {
      if (f.showIf && !f.showIf(values)) continue;
      const v = values[f.key];
      if (f.required && (v === undefined || v === null || String(v).trim() === "")) {
        setProblem(t("settings.errors.required", { field: t(f.labelKey) }));
        return;
      }
    }
    const invalid = config.validate?.(values, rows, editing);
    if (invalid) {
      setProblem(t(invalid));
      return;
    }
    setBusy(true);
    try {
      const base = config.toRow ? config.toRow(values) : { ...values };
      const payload: Record<string, unknown> = { ...base };
      // A new row sends every branch; a change sends only the branches the person touched.
      const wanted = Object.fromEntries(
        activeBranches
          .filter((b) => !editing || b.id in branchOn)
          .map((b) => [b.id, branchIsOn(b.id)]),
      );
      if (editing) {
        for (const f of config.fields) if (f.lockedOnEdit) delete payload[f.key];
        await repo.update(config.table, editing.id, payload);
        if (config.links) await saveLinks(repo, config.links.table, editing.id, wanted);
      } else {
        if (config.scope === "workspace") payload.workspace_id = workspaceId;
        const created = await repo.insert<Row>(config.table, payload);
        if (config.links) {
          // The row is there now: if its branches fail, Save again finishes it instead of adding a second.
          setEditing(created);
          setBranchOn((cur) => ({ ...wanted, ...cur }));
          await reload();
          await saveLinks(repo, config.links.table, created.id, wanted);
        }
      }
      setOpen(false);
      setSaved(true);
      await reload();
      setLinksTick((n) => n + 1);
    } catch (e) {
      setProblem(saveError(e));
      // Some branches may be saved and others not: read again what the database has.
      setLinksTick((n) => n + 1);
    } finally {
      setBusy(false);
    }
  };

  // Switching a row on or off runs at once, with Undo for a few seconds (standard 6.1 section
  // 9.10). Undo saves the reverse switch as its own change, so the audit trail keeps both.
  const undo = useUndo();
  const setActive = async (row: Row, next: boolean) => {
    await repo.update(config.table, row.id, { [config.activeKey ?? "is_active"]: next });
    await reload();
  };
  const toggleActive = async (row: Row, next: boolean) => {
    try {
      await setActive(row, next);
      const name = String(row.name ?? row.label ?? "");
      undo.offer(
        t(next ? "settings.common.switchedOn" : "settings.common.switchedOff", { name }),
        async () => {
          try {
            await setActive(row, !next);
          } catch (e) {
            setProblem(saveError(e));
          }
        },
      );
    } catch (e) {
      setProblem(saveError(e));
    }
  };

  const set = (key: string, v: unknown) => setValues((cur) => ({ ...cur, [key]: v }));

  const columns: Column<Row>[] = [
    ...config.columns.map((c) => ({
      key: c.key,
      header: t(c.headerKey),
      render: c.render ?? ((r: Row) => String(r[c.key] ?? "")),
    })),
    {
      key: "__active",
      header: t("settings.common.active"),
      render: (r: Row) => (
        <Toggle
          checked={Boolean(r[config.activeKey ?? "is_active"])}
          disabled={!mayChange}
          onChange={(n) => void toggleActive(r, n)}
          ariaLabel={`${String(r.name ?? r.label ?? r.id)}: ${t("settings.common.active")}`}
        />
      ),
    },
    ...(mayChange
      ? [
          {
            key: "__edit",
            header: "",
            render: (r: Row) => (
              <Button
                variant="ghost"
                size="sm"
                title={t("settings.common.edit")}
                icon={<Icon name="settings" />}
                onClick={() => openForm(r)}
              />
            ),
          },
        ]
      : []),
  ];

  return (
    <div className="settings-page">
      <PageHeader title={t(config.titleKey)} breadcrumbs={[t(config.breadcrumbKey)]} tabs={tabs} />
      {/* Add stands with its list, also on a wide screen: the top bar is too far from it. */}
      <div className="settings-toolbar">
        {config.scope === "workspace" ? (
          <WorkspacePicker
            workspaces={activeWorkspaces}
            value={workspaceId}
            onChange={setWorkspaceId}
          />
        ) : null}
        {mayChange ? (
          <Button
            variant="primary"
            icon={<Icon name="plus" />}
            disabled={Boolean(blocked) || noWorkspace}
            onClick={() => openForm(null)}
          >
            {t(config.addKey)}
          </Button>
        ) : null}
      </div>
      {noWorkspace && !workspaces.loading ? (
        <p className="settings-note">
          {t("settings.common.noWorkspace")}{" "}
          <Link href="/settings/workspaces" className="hd-focusable">
            {t("settings.nav.workspaces")}
          </Link>
        </p>
      ) : null}
      <p className="settings-note">{t("settings.common.offNotDeleted")}</p>
      {blocked ? <p className="settings-note">{t(blocked)}</p> : null}
      {error || workspaces.error ? (
        <p role="alert" className="settings-error">
          {error ?? workspaces.error}
        </p>
      ) : null}
      {problem && !open ? (
        <p role="alert" className="settings-error">
          {problem}
        </p>
      ) : null}
      <Card flush>
        <SavedSignal show={saved} />
        <div className="settings-table">
          <DataTable
            columns={columns}
            rows={config.isRowShown ? rows.filter(config.isRowShown) : rows}
            dense
            empty={loading ? t("settings.common.loading") : t(config.emptyKey)}
          />
        </div>
      </Card>

      <Dialog
        open={open}
        title={t(editing ? "settings.common.editTitle" : "settings.common.addTitle")}
        onClose={() => setOpen(false)}
        footer={
          <>
            <Button variant="secondary" onClick={() => setOpen(false)}>
              {t("settings.common.cancel")}
            </Button>
            <ActionButton variant="primary" doneLabel={false} busy={busy} onAction={save}>
              {t("settings.common.save")}
            </ActionButton>
          </>
        }
      >
        <form
          className="settings-form"
          onSubmit={(e) => {
            e.preventDefault();
            void save();
          }}
        >
          {config.fields
            .filter((f) => !f.showIf || f.showIf(values))
            .map((f) => {
              const label = t(f.labelKey);
              const hint = f.hintKey ? t(f.hintKey) : undefined;
              const locked = Boolean(editing && f.lockedOnEdit);
              if (f.kind === "toggle")
                return (
                  <Toggle
                    key={f.key}
                    label={label}
                    hint={hint}
                    checked={Boolean(values[f.key])}
                    disabled={locked}
                    onChange={(n) => set(f.key, n)}
                  />
                );
              if (f.kind === "select")
                return (
                  <Field
                    key={f.key}
                    id={`f-${f.key}`}
                    label={label}
                    hint={hint}
                    required={f.required}
                  >
                    <Select
                      id={`f-${f.key}`}
                      value={String(values[f.key] ?? "")}
                      disabled={locked}
                      onChange={(e) => set(f.key, e.target.value)}
                      options={f.optionsFrom ? (dyn[f.key] ?? []) : (f.options ?? [])}
                    />
                  </Field>
                );
              if (f.kind === "longtext" || f.kind === "lines")
                return (
                  <Field
                    key={f.key}
                    id={`f-${f.key}`}
                    label={label}
                    hint={hint}
                    required={f.required}
                  >
                    <textarea
                      id={`f-${f.key}`}
                      className="settings-textarea"
                      value={String(values[f.key] ?? "")}
                      maxLength={f.maxLength}
                      onChange={(e) => set(f.key, e.target.value)}
                    />
                  </Field>
                );
              if (f.kind === "tel")
                return (
                  <Field
                    key={f.key}
                    id={`f-${f.key}`}
                    label={label}
                    hint={hint}
                    required={f.required}
                  >
                    <PhoneInput
                      id={`f-${f.key}`}
                      value={String(values[f.key] ?? "")}
                      defaultCode={phoneCode}
                      disabled={locked}
                      onChange={(v) => set(f.key, v)}
                    />
                  </Field>
                );
              return (
                <Field
                  key={f.key}
                  id={`f-${f.key}`}
                  label={label}
                  hint={hint}
                  required={f.required}
                >
                  <Input
                    id={`f-${f.key}`}
                    type="text"
                    value={String(values[f.key] ?? "")}
                    maxLength={f.maxLength}
                    disabled={locked}
                    onChange={(e) => set(f.key, e.target.value)}
                  />
                </Field>
              );
            })}
          {config.links ? (
            <Field id="ls-1" label={t(config.links.labelKey)}>
              {linksFailed ? (
                <p role="alert" className="settings-error">
                  {t("settings.errors.load")}
                </p>
              ) : onlyOffered && !offeredHere ? (
                <p className="settings-note">{t("settings.common.loading")}</p>
              ) : config.links.noneOfferedKey && !activeBranches.length ? (
                <p className="settings-note">{t(config.links.noneOfferedKey)}</p>
              ) : (
                <ToggleList
                  items={activeBranches.map((b) => ({
                    id: b.id,
                    label: b.name,
                    checked: branchIsOn(b.id),
                  }))}
                  onChange={(id, n) => setBranchOn((cur) => ({ ...cur, [id]: n }))}
                />
              )}
            </Field>
          ) : null}
          {problem ? (
            <p role="alert" className="settings-error">
              {problem}
            </p>
          ) : null}
        </form>
      </Dialog>
      {undo.toast}
    </div>
  );
}

export { linesToArray };
