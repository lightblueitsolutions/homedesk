"use client";

import { useMemo, useState } from "react";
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
  Toggle,
  Select,
  StageTrack,
  type Column,
} from "@/core/ui";
import { colours, type Colour, type Stage, type StageTag, type Workspace } from "../types";
import { isSystemStage, moveStage, movableStages, sortStages } from "../validation";
import { saveError, useRows } from "./useRows";
import { useSettingsRepository } from "./SettingsProvider";
import { WorkspacePicker } from "./WorkspacePicker";
import { useMayChange } from "@/core/ui/may-change";
import "./settings.css";

const ownTags: StageTag[] = ["ready", "dispatched", "in_progress", "on_hold"];

/**
 * Stages of one workspace (5.2). Ibrahim: as many stages as the tenant wants, no minimum.
 * New, Completed and Cancelled are always there; Verification follows the workspace switch.
 */
export function StagesScreen({
  workspaceId: fixedWorkspaceId,
  embedded = false,
  onChanged,
}: {
  /** Shows the pipeline of this one workspace (the workspace page), without the picker. */
  workspaceId?: string;
  /** Inside the workspace page: no page header of its own. */
  embedded?: boolean;
  /** Told after each saved change, so the workspace page can refresh its payment stage choices. */
  onChanged?: () => void;
} = {}) {
  const repo = useSettingsRepository();
  const mayChange = useMayChange();
  const workspaces = useRows<Workspace>("workspaces");
  const [picked, setWorkspaceId] = useState("");
  const active = useMemo(() => workspaces.rows.filter((w) => w.is_active), [workspaces.rows]);
  const workspaceId = fixedWorkspaceId || picked || active[0]?.id || "";

  const { rows, loading, error, reload } = useRows<Stage>("workspace_stages", {
    workspace_id: workspaceId || "none",
  });
  const stages = useMemo(() => sortStages(rows), [rows]);
  const workspace = workspaces.rows.find((w) => w.id === workspaceId);
  const [editing, setEditing] = useState<Stage | null>(null);
  const [open, setOpen] = useState(false);
  const [form, setForm] = useState<{ name: string; tag: StageTag; colour: Colour }>({
    name: "",
    tag: "ready",
    colour: "blue",
  });
  const [problem, setProblem] = useState<string | null>(null);

  const run = async (fn: () => Promise<unknown>) => {
    try {
      await fn();
      setProblem(null);
      await reload();
      onChanged?.();
    } catch (e) {
      setProblem(saveError(e));
    }
  };

  const openForm = (s: Stage | null) => {
    setEditing(s);
    setForm(
      s
        ? { name: s.name, tag: s.tag, colour: s.colour }
        : { name: "", tag: "ready", colour: "blue" },
    );
    setProblem(null);
    setOpen(true);
  };

  const save = async () => {
    if (form.name.trim().length < 2) {
      setProblem(t("settings.stages.invalid"));
      return;
    }
    if (
      stages.some(
        (s) => s.id !== editing?.id && s.name.toLowerCase() === form.name.trim().toLowerCase(),
      )
    ) {
      setProblem(t("settings.stages.duplicate"));
      return;
    }
    const top = Math.max(0, ...movableStages(stages).map((s) => s.sort_order));
    await run(async () => {
      if (editing)
        await repo.update("workspace_stages", editing.id, {
          name: form.name.trim(),
          colour: form.colour,
        });
      else
        await repo.insert("workspace_stages", {
          workspace_id: workspaceId,
          name: form.name.trim(),
          tag: form.tag,
          colour: form.colour,
          sort_order: top + 10,
        });
      setOpen(false);
    });
  };

  const movable = movableStages(stages);
  const columns: Column<Stage>[] = [
    {
      key: "name",
      header: t("settings.stages.name"),
      render: (s) => (
        <>
          <span className="settings-swatch" data-colour={s.colour} aria-hidden="true" />
          {s.name}
          {workspace?.payment_collect_stage_id === s.id ? (
            <span className="settings-tag">{t("settings.stages.paymentHere")}</span>
          ) : null}
        </>
      ),
    },
    {
      key: "tag",
      header: t("settings.stages.meaning"),
      render: (s) => t(`settings.stageTags.${s.tag}`),
    },
    {
      key: "order",
      header: t("settings.stages.order"),
      render: (s) =>
        isSystemStage(s) ? (
          <span className="settings-note">{t("settings.stages.fixed")}</span>
        ) : (
          <span className="settings-actions">
            <Button
              variant="ghost"
              size="sm"
              title={t("settings.stages.moveUp")}
              icon={<Icon name="arrowUp" />}
              disabled={!mayChange || movable[0]?.id === s.id}
              onClick={() =>
                void run(() => repo.reorderStages(workspaceId, moveStage(stages, s.id, -1)))
              }
            />
            <Button
              variant="ghost"
              size="sm"
              title={t("settings.stages.moveDown")}
              icon={<Icon name="arrowDown" />}
              disabled={!mayChange || movable[movable.length - 1]?.id === s.id}
              onClick={() =>
                void run(() => repo.reorderStages(workspaceId, moveStage(stages, s.id, 1)))
              }
            />
          </span>
        ),
    },
    {
      key: "shown",
      header: t("settings.stages.shown"),
      render: (s) => (
        <Toggle
          checked={!s.is_hidden}
          disabled={!mayChange || isSystemStage(s)}
          ariaLabel={`${s.name}: ${t("settings.stages.shown")}`}
          onChange={(n) => void run(() => repo.update("workspace_stages", s.id, { is_hidden: !n }))}
        />
      ),
    },
    ...(mayChange
      ? [
          {
            key: "edit",
            header: "",
            render: (s: Stage) => (
              <Button
                variant="ghost"
                size="sm"
                title={t("settings.common.edit")}
                icon={<Icon name="settings" />}
                onClick={() => openForm(s)}
              />
            ),
          },
        ]
      : []),
  ];

  const track = stages
    .filter((s) => !s.is_hidden && s.tag !== "cancelled")
    .map((s, i) => ({
      id: s.id,
      label: s.name,
      state: i === 0 ? ("current" as const) : ("todo" as const),
    }));

  const addButton = mayChange ? (
    <Button
      variant="primary"
      icon={<Icon name="plus" />}
      disabled={!workspaceId}
      onClick={() => openForm(null)}
    >
      {t("settings.stages.add")}
    </Button>
  ) : undefined;

  return (
    <div className={embedded ? "settings-section" : "settings-page"}>
      {embedded ? (
        <div className="settings-section__bar">{addButton}</div>
      ) : (
        <PageHeader
          title={t("settings.stages.title")}
          breadcrumbs={[t("settings.breadcrumb")]}
          actions={addButton}
        />
      )}
      {fixedWorkspaceId ? null : (
        <WorkspacePicker workspaces={active} value={workspaceId} onChange={setWorkspaceId} />
      )}
      <p className="settings-note">{t("settings.stages.intro")}</p>
      <p className="settings-note">{t("settings.stages.hideNotDelete")}</p>
      {workspace?.is_pending_leads_on ? (
        <p className="settings-note">{t("settings.stages.pendingOn")}</p>
      ) : null}
      {error || problem ? (
        <p role="alert" className="settings-error">
          {error ?? problem}
        </p>
      ) : null}
      {track.length ? (
        <Card title={t("settings.stages.preview")}>
          <StageTrack stages={track} />
        </Card>
      ) : null}
      <Card flush>
        <div className="settings-table">
          <DataTable
            columns={columns}
            rows={stages}
            dense
            empty={loading ? t("settings.common.loading") : t("settings.stages.empty")}
          />
        </div>
      </Card>
      <Dialog
        open={open}
        title={t(editing ? "settings.stages.editTitle" : "settings.stages.add")}
        onClose={() => setOpen(false)}
        footer={
          <>
            <Button variant="secondary" onClick={() => setOpen(false)}>
              {t("settings.common.cancel")}
            </Button>
            <ActionButton doneLabel={false} variant="primary" onAction={() => save()}>
              {t("settings.common.save")}
            </ActionButton>
          </>
        }
      >
        <div className="settings-form">
          <Field id="st-1" label={t("settings.stages.name")} required>
            <Input
              id="st-1"
              value={form.name}
              maxLength={40}
              onChange={(e) => setForm({ ...form, name: e.target.value })}
            />
          </Field>
          {!editing ? (
            <Field
              id="st-2"
              label={t("settings.stages.meaning")}
              hint={t("settings.stages.meaningHint")}
              required
            >
              <Select
                id="st-2"
                value={form.tag}
                onChange={(e) => setForm({ ...form, tag: e.target.value as StageTag })}
                options={ownTags.map((x) => ({ value: x, label: t(`settings.stageTags.${x}`) }))}
              />
            </Field>
          ) : null}
          <Field id="st-3" label={t("settings.common.colour")}>
            <Select
              id="st-3"
              value={form.colour}
              onChange={(e) => setForm({ ...form, colour: e.target.value as Colour })}
              options={colours.map((c) => ({ value: c, label: t(`settings.colours.${c}`) }))}
            />
          </Field>
          {problem ? (
            <p role="alert" className="settings-error">
              {problem}
            </p>
          ) : null}
        </div>
      </Dialog>
    </div>
  );
}
