"use client";

import { useState } from "react";
import { t } from "@/core/i18n";
import {
  Button,
  Card,
  DataTable,
  Dialog,
  Field,
  Icon,
  Input,
  PageHeader,
  RowToggle,
  Select,
  type Column,
} from "@/core/ui";
import type { Workspace } from "../types";
import { MAX_WORKSPACES } from "../validation";
import { REPEAT_MINUTES } from "@/modules/messaging/sound/sounds";
import { saveError, useRows } from "./useRows";
import { useSettingsRepository } from "./SettingsProvider";
import "./settings.css";

const types = ["product_delivery", "service"] as const;
/** Minutes offered between pending lead reminders (the database allows 2 to 120). */
/** The same choices as Settings, Pending lead sound (DL-170: 1 to 120 minutes). */
export const REMINDER_MINUTES = REPEAT_MINUTES;

/** Workspaces (5.1) with the per-workspace switches: Pending leads and Verification. */
export function WorkspacesScreen() {
  const repo = useSettingsRepository();
  const { rows, loading, error, reload } = useRows<Workspace>("workspaces");
  const [open, setOpen] = useState(false);
  const [form, setForm] = useState({
    display_name: "",
    workspace_type: "product_delivery",
    job_number_prefix: "",
  });
  const [problem, setProblem] = useState<string | null>(null);

  const patch = async (w: Workspace, change: Partial<Workspace>) => {
    try {
      await repo.update("workspaces", w.id, change);
      setProblem(null);
      await reload();
    } catch (e) {
      setProblem(saveError(e));
    }
  };

  const create = async () => {
    if (form.display_name.trim().length < 2 || !/^[A-Z]{2,4}$/.test(form.job_number_prefix)) {
      setProblem(t("settings.workspaces.invalid"));
      return;
    }
    try {
      await repo.insert("workspaces", {
        ...form,
        display_name: form.display_name.trim(),
        sort_order: rows.length + 1,
      });
      setOpen(false);
      setProblem(null);
      setForm({ display_name: "", workspace_type: "product_delivery", job_number_prefix: "" });
      await reload();
    } catch (e) {
      setProblem(saveError(e));
    }
  };

  const columns: Column<Workspace>[] = [
    { key: "display_name", header: t("settings.common.name") },
    { key: "job_number_prefix", header: t("settings.workspaces.prefix"), code: true },
    {
      key: "workspace_type",
      header: t("settings.workspaces.type"),
      render: (w) => t(`settings.workspaceTypes.${w.workspace_type}`),
    },
    {
      key: "is_pending_leads_on",
      header: t("settings.workspaces.pendingLeads"),
      render: (w) => (
        <RowToggle
          checked={w.is_pending_leads_on}
          rowLabel={`${w.display_name}: ${t("settings.workspaces.pendingLeads")}`}
          onChange={(n) => void patch(w, { is_pending_leads_on: n })}
        />
      ),
    },
    {
      key: "is_pending_reminder_on",
      header: t("settings.workspaces.reminders"),
      render: (w) =>
        w.is_pending_leads_on ? (
          <div className="settings-inline">
            <RowToggle
              checked={w.is_pending_reminder_on}
              rowLabel={`${w.display_name}: ${t("settings.workspaces.reminders")}`}
              onChange={(n) => void patch(w, { is_pending_reminder_on: n })}
            />
            {w.is_pending_reminder_on ? (
              <Select
                aria-label={`${w.display_name}: ${t("settings.workspaces.reminderEvery")}`}
                value={String(w.pending_reminder_minutes)}
                onChange={(e) =>
                  void patch(w, { pending_reminder_minutes: Number(e.target.value) })
                }
                options={REMINDER_MINUTES.map((n) => ({
                  value: String(n),
                  label: t("settings.workspaces.minutes", { n }),
                }))}
              />
            ) : null}
          </div>
        ) : (
          <span className="settings-muted">{t("settings.workspaces.remindersOff")}</span>
        ),
    },
    {
      key: "is_verification_required",
      header: t("settings.workspaces.verification"),
      render: (w) => (
        <RowToggle
          checked={w.is_verification_required}
          rowLabel={`${w.display_name}: ${t("settings.workspaces.verification")}`}
          onChange={(n) => void patch(w, { is_verification_required: n })}
        />
      ),
    },
    {
      key: "is_active",
      header: t("settings.common.active"),
      render: (w) => (
        <RowToggle
          checked={w.is_active}
          rowLabel={`${w.display_name}: ${t("settings.common.active")}`}
          onChange={(n) => void patch(w, { is_active: n })}
        />
      ),
    },
  ];

  return (
    <div className="settings-page">
      <PageHeader
        title={t("settings.workspaces.title")}
        breadcrumbs={[t("settings.breadcrumb")]}
        actions={
          <Button
            variant="primary"
            icon={<Icon name="plus" />}
            disabled={rows.length >= MAX_WORKSPACES}
            onClick={() => {
              setProblem(null);
              setOpen(true);
            }}
          >
            {t("settings.workspaces.add")}
          </Button>
        }
      />
      <p className="settings-note">{t("settings.workspaces.pendingHint")}</p>
      <p className="settings-note">{t("settings.workspaces.reminderHint")}</p>
      {rows.length >= MAX_WORKSPACES ? (
        <p className="settings-note">{t("settings.workspaces.limit")}</p>
      ) : null}
      {error || problem ? (
        <p role="alert" className="settings-error">
          {error ?? problem}
        </p>
      ) : null}
      <Card flush>
        <div className="settings-table">
          <DataTable
            columns={columns}
            rows={rows}
            dense
            empty={loading ? t("settings.common.loading") : t("settings.workspaces.empty")}
          />
        </div>
      </Card>
      <Dialog
        open={open}
        title={t("settings.workspaces.add")}
        onClose={() => setOpen(false)}
        footer={
          <>
            <Button variant="secondary" onClick={() => setOpen(false)}>
              {t("settings.common.cancel")}
            </Button>
            <Button variant="primary" onClick={() => void create()}>
              {t("settings.common.save")}
            </Button>
          </>
        }
      >
        <div className="settings-form">
          <Field id="ws-1" label={t("settings.common.name")} required>
            <Input
              id="ws-1"
              value={form.display_name}
              maxLength={60}
              onChange={(e) => setForm({ ...form, display_name: e.target.value })}
            />
          </Field>
          <Field id="ws-2" label={t("settings.workspaces.type")} required>
            <Select
              id="ws-2"
              value={form.workspace_type}
              onChange={(e) => setForm({ ...form, workspace_type: e.target.value })}
              options={types.map((x) => ({ value: x, label: t(`settings.workspaceTypes.${x}`) }))}
            />
          </Field>
          <Field
            id="ws-3"
            label={t("settings.workspaces.prefix")}
            hint={t("settings.workspaces.prefixHint")}
            required
          >
            <Input
              id="ws-3"
              value={form.job_number_prefix}
              maxLength={4}
              mono
              onChange={(e) =>
                setForm({ ...form, job_number_prefix: e.target.value.toUpperCase() })
              }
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
