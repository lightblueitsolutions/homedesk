"use client";
import { Still, useMayChange } from "@/core/ui/may-change";

import Link from "next/link";
import { useRouter } from "next/navigation";
import { useState } from "react";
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
  type Column,
} from "@/core/ui";
import type { Workspace } from "../types";
import { MAX_WORKSPACES } from "../validation";
import { REPEAT_MINUTES } from "@/modules/messaging/sound/sounds";
import { saveError, useRows } from "./useRows";
import { useSettingsRepository } from "./SettingsProvider";
import { PaymentChoice } from "@/modules/money/components/CollectDialog";
import "./settings.css";

const types = ["product_delivery", "service"] as const;
const emptyForm = {
  display_name: "",
  workspace_type: "product_delivery" as string,
  job_number_prefix: "",
};
/** Minutes offered between pending lead reminders (the database allows 2 to 120). */
/** The same choices as Settings, Pending lead sound (DL-175: 1 to 120 minutes). */
export const REMINDER_MINUTES = REPEAT_MINUTES;

/**
 * Workspaces (5.1) with the per-workspace switches: Pending leads and Verification. Each row can be
 * edited: the name always (DL-430); type and job number prefix only until the workspace has a job.
 */
/**
 * `offeredIds`: the workspaces switched on in at least one branch; null when that is not known.
 * `maySwitchOn`: only the Owner can switch a workspace on at a branch, so only they get the way there.
 */
export function WorkspacesScreen({
  offeredIds = null,
  maySwitchOn = false,
}: {
  offeredIds?: string[] | null;
  maySwitchOn?: boolean;
}) {
  const router = useRouter();
  const repo = useSettingsRepository();
  const mayChange = useMayChange();
  const { rows, loading, error, reload } = useRows<Workspace>("workspaces");
  const [open, setOpen] = useState(false);
  /** The workspace being edited, or null when adding a new one. */
  const [editing, setEditing] = useState<Workspace | null>(null);
  const [form, setForm] = useState(emptyForm);
  const [problem, setProblem] = useState<string | null>(null);
  const [formProblem, setFormProblem] = useState<string | null>(null);
  /** "Apply to all workspaces" for the payment default (DL-850): open, and the chosen value. */
  const [allOpen, setAllOpen] = useState(false);
  const [allAdvance, setAllAdvance] = useState(false);
  const [allBusy, setAllBusy] = useState(false);
  /** Type and prefix are fixed once the workspace has a job (DL-430). */
  const locked = Boolean(editing?.has_jobs);

  const openAdd = () => {
    setEditing(null);
    setForm(emptyForm);
    setFormProblem(null);
    setOpen(true);
  };
  const openEdit = (w: Workspace) => {
    setEditing(w);
    setForm({
      display_name: w.display_name,
      workspace_type: w.workspace_type,
      job_number_prefix: w.job_number_prefix,
    });
    setFormProblem(null);
    setOpen(true);
  };

  const patch = async (w: Workspace, change: Partial<Workspace>) => {
    try {
      await repo.update("workspaces", w.id, change);
      setProblem(null);
      await reload();
    } catch (e) {
      setProblem(saveError(e));
    }
  };

  const applyToAll = async () => {
    setAllBusy(true);
    try {
      // One save for all workspaces (review S4); on a refusal nothing changed and the dialog stays.
      await repo.setPaymentDefaultAll(allAdvance);
      setProblem(null);
      setAllOpen(false);
    } catch (e) {
      setProblem(saveError(e));
    } finally {
      setAllBusy(false);
      await reload();
    }
  };

  const save = async () => {
    const name = form.display_name.trim();
    if (name.length < 2 || !/^[A-Z]{2,4}$/.test(form.job_number_prefix)) {
      setFormProblem(t("settings.workspaces.invalid"));
      return;
    }
    try {
      if (editing) {
        // Only what changed is sent, so a fixed type or prefix is never touched by a rename.
        const change: Partial<Workspace> = {};
        if (name !== editing.display_name) change.display_name = name;
        if (!locked && form.workspace_type !== editing.workspace_type)
          change.workspace_type = form.workspace_type as Workspace["workspace_type"];
        if (!locked && form.job_number_prefix !== editing.job_number_prefix)
          change.job_number_prefix = form.job_number_prefix;
        if (Object.keys(change).length > 0) await repo.update("workspaces", editing.id, change);
      } else {
        await repo.insert("workspaces", {
          ...form,
          display_name: name,
          sort_order: rows.length + 1,
        });
        router.refresh();
      }
      setOpen(false);
      setEditing(null);
      setFormProblem(null);
      setProblem(null);
      setForm(emptyForm);
      await reload();
    } catch (e) {
      setFormProblem(saveError(e));
    }
  };

  const nowhere = offeredIds
    ? rows.filter((w) => w.is_active && !offeredIds.includes(w.id)).map((w) => w.display_name)
    : [];

  const columns: Column<Workspace>[] = [
    {
      key: "display_name",
      header: t("settings.common.name"),
      render: (w) => (
        <div className="settings-inline">
          <Link
            href={`/settings/workspaces/${w.id}`}
            className="settings-open"
            title={t("settings.workspaces.open", { name: w.display_name })}
          >
            {w.display_name}
          </Link>
          {mayChange ? (
            <Button
              variant="ghost"
              size="sm"
              title={t("settings.workspaces.editOne", { name: w.display_name })}
              icon={<Icon name="settings" />}
              onClick={() => openEdit(w)}
            />
          ) : null}
        </div>
      ),
    },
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
        <Toggle
          checked={w.is_pending_leads_on}
          ariaLabel={`${w.display_name}: ${t("settings.workspaces.pendingLeads")}`}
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
            <Toggle
              checked={w.is_pending_reminder_on}
              ariaLabel={`${w.display_name}: ${t("settings.workspaces.reminders")}`}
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
        <Toggle
          checked={w.is_verification_required}
          ariaLabel={`${w.display_name}: ${t("settings.workspaces.verification")}`}
          onChange={(n) => void patch(w, { is_verification_required: n })}
        />
      ),
    },
    {
      key: "is_advance_payment_default",
      header: t("settings.workspaces.advancePayment"),
      render: (w) => (
        <Toggle
          checked={w.is_advance_payment_default}
          ariaLabel={`${w.display_name}: ${t("settings.workspaces.advancePayment")}`}
          onChange={(n) => void patch(w, { is_advance_payment_default: n })}
        />
      ),
    },
    {
      key: "is_active",
      header: t("settings.common.active"),
      render: (w) => (
        <Toggle
          checked={w.is_active}
          ariaLabel={`${w.display_name}: ${t("settings.common.active")}`}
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
          mayChange ? (
            <>
              <Button
                variant="secondary"
                disabled={!rows.length}
                onClick={() => {
                  setAllAdvance(rows.length > 0 && rows.every((w) => w.is_advance_payment_default));
                  setAllOpen(true);
                }}
              >
                {t("settings.workspaces.applyAll")}
              </Button>
              <Button
                variant="primary"
                icon={<Icon name="plus" />}
                disabled={rows.length >= MAX_WORKSPACES}
                onClick={openAdd}
              >
                {t("settings.workspaces.add")}
              </Button>
            </>
          ) : undefined
        }
      />
      <p className="settings-note">{t("settings.workspaces.openHint")}</p>
      <p className="settings-note">{t("settings.workspaces.pendingHint")}</p>
      <p className="settings-note">{t("settings.workspaces.reminderHint")}</p>
      <p className="settings-note">{t("settings.workspaces.advanceHint")}</p>
      {nowhere.length ? (
        <p className="settings-warn">
          {t("settings.workspaces.nowhere", { names: nowhere.join(", ") })}{" "}
          {maySwitchOn ? (
            <Link className="settings-open" href="/branches">
              {t("settings.workspaces.chooseBranches")}
            </Link>
          ) : null}
        </p>
      ) : null}
      {rows.length >= MAX_WORKSPACES ? (
        <p className="settings-note">{t("settings.workspaces.limit")}</p>
      ) : null}
      {error || problem ? (
        <p role="alert" className="settings-error">
          {error ?? problem}
        </p>
      ) : null}
      <Card flush>
        <div className="settings-table settings-table--wide">
          <Still>
            {" "}
            <DataTable
              columns={columns}
              rows={rows}
              dense
              empty={loading ? t("settings.common.loading") : t("settings.workspaces.empty")}
            />
          </Still>
        </div>
      </Card>
      <Dialog
        open={allOpen}
        title={t("settings.workspaces.applyAllTitle")}
        onClose={() => setAllOpen(false)}
        footer={
          <>
            <Button variant="secondary" onClick={() => setAllOpen(false)} disabled={allBusy}>
              {t("settings.common.cancel")}
            </Button>
            <ActionButton
              busyLabel={t("core.feel.working")}
              doneLabel={false}
              variant="primary"
              onAction={() => applyToAll()}
              disabled={allBusy}
            >
              {t("settings.workspaces.applyAllSave")}
            </ActionButton>
          </>
        }
      >
        <div className="settings-form">
          <PaymentChoice value={allAdvance} onChange={setAllAdvance} />
          <p className="settings-note">{t("settings.workspaces.applyAllHint")}</p>
          {problem ? (
            <p role="alert" className="settings-error">
              {t("settings.workspaces.applyAllFailed")} {problem}
            </p>
          ) : null}
        </div>
      </Dialog>
      <Dialog
        open={open}
        title={
          editing
            ? t("settings.workspaces.editTitle", { name: editing.display_name })
            : t("settings.workspaces.add")
        }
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
              disabled={locked}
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
              disabled={locked}
              value={form.job_number_prefix}
              maxLength={4}
              mono
              onChange={(e) =>
                setForm({ ...form, job_number_prefix: e.target.value.toUpperCase() })
              }
            />
          </Field>
          {locked ? <p className="settings-note">{t("settings.workspaces.lockedNote")}</p> : null}
          {editing ? <p className="settings-note">{t("settings.workspaces.renameNote")}</p> : null}
          {formProblem ? (
            <p role="alert" className="settings-error">
              {formProblem}
            </p>
          ) : null}
        </div>
      </Dialog>
    </div>
  );
}
