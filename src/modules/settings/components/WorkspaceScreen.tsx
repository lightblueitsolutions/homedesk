"use client";
import { MayChange, Still } from "@/core/ui/may-change";

import Link from "next/link";
import { useMemo, useState } from "react";
import { t } from "@/core/i18n";
import {
  ActionButton,
  Card,
  Field,
  Input,
  PageHeader,
  SavedSignal,
  Select,
  Tabs,
  Toggle,
  isSavedNote,
} from "@/core/ui";
import {
  proofRules,
  teamSplits,
  type CompletionRule,
  type ProofRule,
  type Stage,
  type TeamSplit,
  type Workspace,
} from "../types";
import { sortStages } from "../validation";
import { REMINDER_MINUTES } from "./WorkspacesScreen";
import { StagesScreen } from "./StagesScreen";
import { saveError, useRows } from "./useRows";
import { useSettingsRepository } from "./SettingsProvider";
import "./settings.css";

/** The company job rules a workspace can follow ("Same as company"), from Settings, Jobs. */
export interface CompanyJobRules {
  autoCancelAt: string;
  isCompletionAssignedOnly: boolean;
}

type Section = "basics" | "pipeline" | "payment" | "rules";
const sections: Section[] = ["basics", "pipeline", "payment", "rules"];
const types = ["product_delivery", "service"] as const;
/** Stages that can hold the payment step (the database checks the same, DL-1901). */
const payableTags = ["ready", "dispatched", "in_progress"];

/** "15:30:00" or "15:30" → "15:30" (for the time box); null stays null. */
export function hhmm(v: string | null | undefined): string | null {
  if (!v) return null;
  const m = /^(\d{2}):(\d{2})/.exec(v);
  return m ? `${m[1]}:${m[2]}` : null;
}

/** "15:30" → "3:30 PM", for "Same as company (3:00 AM)". */
export function clockText(v: string): string {
  const m = /^(\d{1,2}):(\d{2})/.exec(v);
  if (!m) return v;
  const h = Number(m[1]);
  const suffix = h < 12 ? "AM" : "PM";
  return `${h % 12 === 0 ? 12 : h % 12}:${m[2]} ${suffix}`;
}

/**
 * One workspace: its basics, its pipeline (the stages its orders move through), when and by whom
 * payment is collected, and its rules (Ibrahim, 1 Dec 2026; DL-1900 to DL-1905). The payment and
 * job rules are the Owner's; everyone else with Manage settings sees them read only.
 */
export function WorkspaceScreen({
  workspaceId,
  isOwner,
  mayStages = true,
  company,
}: {
  workspaceId: string;
  isOwner: boolean;
  mayStages?: boolean;
  company: CompanyJobRules;
}) {
  const repo = useSettingsRepository();
  const { rows, loading, error, reload } = useRows<Workspace>("workspaces");
  const stagesRows = useRows<Stage>("workspace_stages", { workspace_id: workspaceId });
  const workspace = rows.find((w) => w.id === workspaceId) ?? null;
  const [section, setSection] = useState<Section>("basics");
  const [problem, setProblem] = useState<string | null>(null);
  const [notice, setNotice] = useState<string | null>(null);

  const patch = async (change: Partial<Workspace>) => {
    if (!workspace) return;
    setNotice(null);
    try {
      await repo.update("workspaces", workspace.id, change);
      setProblem(null);
      setNotice(t("settings.workspace.saved"));
      await reload();
    } catch (e) {
      setProblem(saveError(e));
    }
  };

  if (!workspace) {
    return (
      <div className="settings-page">
        <BackLink />
        <p
          className={error ? "settings-error" : "settings-note"}
          role={error ? "alert" : undefined}
        >
          {error ?? (loading ? t("settings.common.loading") : t("settings.workspace.notFound"))}
        </p>
      </div>
    );
  }

  return (
    <div className="settings-page">
      <BackLink />
      <PageHeader
        title={workspace.display_name}
        breadcrumbs={[t("settings.breadcrumb"), t("settings.workspaces.title")]}
        meta={t(`settings.workspaceTypes.${workspace.workspace_type}`)}
        tabs={
          <Tabs
            items={sections.map((s) => ({ id: s, label: t(`settings.workspace.tabs.${s}`) }))}
            value={section}
            onChange={(id) => {
              setSection(id as Section);
              setProblem(null);
              setNotice(null);
            }}
          />
        }
      />
      {problem ? (
        <p role="alert" className="settings-error">
          {problem}
        </p>
      ) : null}
      <SavedSignal
        show={isSavedNote(notice ? { ok: true, text: notice } : null)}
        message={notice ?? undefined}
      />
      {notice && !isSavedNote({ ok: true, text: notice }) ? (
        <p role="status" className="settings-note">
          {notice}
        </p>
      ) : null}

      {section === "pipeline" ? (
        // The stages have a right of their own (Settings, Stages).
        <MayChange ok={mayStages}>
          <p className="settings-note">{t("settings.workspace.pipelineIntro")}</p>
          <StagesScreen
            workspaceId={workspace.id}
            embedded
            onChanged={() => void stagesRows.reload()}
          />
        </MayChange>
      ) : null}
      <Still>
        {section === "pipeline" ? null : section === "basics" ? (
          <Basics
            // A fresh form whenever the saved values change (no copying state in an effect).
            key={`${workspace.display_name}|${workspace.workspace_type}|${workspace.job_number_prefix}`}
            workspace={workspace}
            onSave={patch}
          />
        ) : section === "payment" ? (
          <Payment
            workspace={workspace}
            stages={stagesRows.rows}
            isOwner={isOwner}
            onSave={patch}
          />
        ) : (
          <>
            <Rules
              key={workspace.pending_auto_cancel_at ?? "company"}
              workspace={workspace}
              company={company}
              isOwner={isOwner}
              onSave={patch}
            />
            <ProofAndTeam
              key={`lead-${workspace.lead_worker_share_percent}`}
              workspace={workspace}
              isOwner={isOwner}
              onSave={patch}
            />
          </>
        )}
      </Still>
    </div>
  );
}

function BackLink() {
  return (
    <Link href="/settings/workspaces" className="settings-back">
      {t("settings.workspace.back")}
    </Link>
  );
}

function Basics({
  workspace,
  onSave,
}: {
  workspace: Workspace;
  onSave: (c: Partial<Workspace>) => Promise<void>;
}) {
  const locked = Boolean(workspace.has_jobs);
  const [form, setForm] = useState({
    display_name: workspace.display_name,
    workspace_type: workspace.workspace_type as string,
    job_number_prefix: workspace.job_number_prefix,
  });
  const [formProblem, setFormProblem] = useState<string | null>(null);

  const save = async () => {
    const name = form.display_name.trim();
    if (name.length < 2 || !/^[A-Z]{2,4}$/.test(form.job_number_prefix)) {
      setFormProblem(t("settings.workspaces.invalid"));
      return;
    }
    setFormProblem(null);
    // Only what changed is sent, so a fixed type or prefix is never touched by a rename (DL-430).
    const change: Partial<Workspace> = {};
    if (name !== workspace.display_name) change.display_name = name;
    if (!locked && form.workspace_type !== workspace.workspace_type)
      change.workspace_type = form.workspace_type as Workspace["workspace_type"];
    if (!locked && form.job_number_prefix !== workspace.job_number_prefix)
      change.job_number_prefix = form.job_number_prefix;
    if (Object.keys(change).length > 0) await onSave(change);
  };

  return (
    <Card title={t("settings.workspace.tabs.basics")}>
      <div className="settings-form settings-form--narrow">
        <p className="settings-note">{t("settings.workspace.basicsIntro")}</p>
        <Field id="wb-1" label={t("settings.common.name")} required>
          <Input
            id="wb-1"
            value={form.display_name}
            maxLength={60}
            onChange={(e) => setForm({ ...form, display_name: e.target.value })}
          />
        </Field>
        <Field id="wb-2" label={t("settings.workspaces.type")} required>
          <Select
            id="wb-2"
            disabled={locked}
            value={form.workspace_type}
            onChange={(e) => setForm({ ...form, workspace_type: e.target.value })}
            options={types.map((x) => ({ value: x, label: t(`settings.workspaceTypes.${x}`) }))}
          />
        </Field>
        <Field
          id="wb-3"
          label={t("settings.workspaces.prefix")}
          hint={t("settings.workspaces.prefixHint")}
          required
        >
          <Input
            id="wb-3"
            disabled={locked}
            value={form.job_number_prefix}
            maxLength={4}
            mono
            onChange={(e) => setForm({ ...form, job_number_prefix: e.target.value.toUpperCase() })}
          />
        </Field>
        {locked ? <p className="settings-note">{t("settings.workspaces.lockedNote")}</p> : null}
        <Toggle
          label={t("settings.workspace.active")}
          checked={workspace.is_active}
          onChange={(n) => void onSave({ is_active: n })}
        />
        {formProblem ? (
          <p role="alert" className="settings-error">
            {formProblem}
          </p>
        ) : null}
        <div className="settings-actions">
          <ActionButton doneLabel={false} variant="primary" onAction={() => save()}>
            {t("settings.workspace.save")}
          </ActionButton>
        </div>
      </div>
    </Card>
  );
}

function Payment({
  workspace,
  stages,
  isOwner,
  onSave,
}: {
  workspace: Workspace;
  stages: Stage[];
  isOwner: boolean;
  onSave: (c: Partial<Workspace>) => Promise<void>;
}) {
  const choices = useMemo(
    () => sortStages(stages).filter((s) => !s.is_hidden && payableTags.includes(s.tag)),
    [stages],
  );
  const current = choices.find((s) => s.id === workspace.payment_collect_stage_id) ?? null;
  return (
    <Card title={t("settings.workspace.tabs.payment")}>
      <div className="settings-form settings-form--narrow">
        <p className="settings-note">{t("settings.workspace.paymentIntro")}</p>
        <Field
          id="wp-collect"
          label={t("settings.workspace.collectAt")}
          hint={t("settings.workspace.collectAtHint")}
        >
          <Select
            id="wp-collect"
            disabled={!isOwner}
            value={current?.id ?? ""}
            onChange={(e) => void onSave({ payment_collect_stage_id: e.target.value || null })}
            options={[
              { value: "", label: t("settings.workspace.collectAtCompleted") },
              ...choices.map((s) => ({ value: s.id, label: s.name })),
            ]}
          />
        </Field>
        <p className="settings-note">
          {current
            ? t("settings.workspace.collectAtNote", { stage: current.name })
            : t("settings.workspace.collectAtHiddenNote")}
        </p>
        <Toggle
          label={t("settings.workspace.fieldPayment")}
          hint={t("settings.workspace.fieldPaymentHint")}
          checked={workspace.is_field_payment_allowed}
          disabled={!isOwner}
          onChange={(n) => void onSave({ is_field_payment_allowed: n })}
        />
        <Toggle
          label={t("settings.workspace.advance")}
          hint={t("settings.workspace.advanceHint")}
          checked={workspace.is_advance_payment_default}
          onChange={(n) => void onSave({ is_advance_payment_default: n })}
        />
        <Toggle
          label={t("settings.workspace.advanceHold")}
          hint={t("settings.workspace.advanceHoldHint")}
          checked={workspace.is_advance_hold_dispatch}
          disabled={!isOwner}
          onChange={(n) => void onSave({ is_advance_hold_dispatch: n })}
        />
        {!isOwner ? <p className="settings-note">{t("settings.workspace.ownerOnly")}</p> : null}
      </div>
    </Card>
  );
}

function Rules({
  workspace,
  company,
  isOwner,
  onSave,
}: {
  workspace: Workspace;
  company: CompanyJobRules;
  isOwner: boolean;
  onSave: (c: Partial<Workspace>) => Promise<void>;
}) {
  const own = hhmm(workspace.pending_auto_cancel_at);
  const [time, setTime] = useState(own ?? hhmm(company.autoCancelAt) ?? "03:00");
  const companyTime = clockText(hhmm(company.autoCancelAt) ?? "03:00");
  const companyCompletion = company.isCompletionAssignedOnly
    ? t("settings.workspace.companyAssignedOn")
    : t("settings.workspace.companyAssignedOff");

  return (
    <Card title={t("settings.workspace.tabs.rules")}>
      <div className="settings-form settings-form--narrow">
        <p className="settings-note">{t("settings.workspace.rulesIntro")}</p>
        <Field
          id="wr-complete"
          label={t("settings.workspace.completion")}
          hint={t("settings.workspace.completionHint")}
        >
          <Select
            id="wr-complete"
            disabled={!isOwner}
            value={workspace.completion_rule}
            onChange={(e) => void onSave({ completion_rule: e.target.value as CompletionRule })}
            options={[
              {
                value: "company",
                label: t("settings.workspace.completionCompany", { value: companyCompletion }),
              },
              { value: "assigned_only", label: t("settings.workspace.completionAssigned") },
              { value: "anyone_allowed", label: t("settings.workspace.completionAnyone") },
            ]}
          />
        </Field>
        <Toggle
          label={t("settings.workspace.pendingLeads")}
          hint={t("settings.workspace.pendingLeadsHint")}
          checked={workspace.is_pending_leads_on}
          onChange={(n) => void onSave({ is_pending_leads_on: n })}
        />
        {workspace.is_pending_leads_on ? (
          <>
            <div className="settings-inline">
              <Toggle
                label={t("settings.workspace.reminders")}
                checked={workspace.is_pending_reminder_on}
                onChange={(n) => void onSave({ is_pending_reminder_on: n })}
              />
              {workspace.is_pending_reminder_on ? (
                <Select
                  aria-label={t("settings.workspaces.reminderEvery")}
                  value={String(workspace.pending_reminder_minutes)}
                  onChange={(e) =>
                    void onSave({ pending_reminder_minutes: Number(e.target.value) })
                  }
                  options={REMINDER_MINUTES.map((n) => ({
                    value: String(n),
                    label: t("settings.workspaces.minutes", { n }),
                  }))}
                />
              ) : null}
            </div>
            <Field
              id="wr-cancel"
              label={t("settings.workspace.autoCancel")}
              hint={t("settings.workspace.autoCancelHint")}
            >
              <Select
                id="wr-cancel"
                disabled={!isOwner}
                value={own ? "own" : "company"}
                onChange={(e) =>
                  void onSave({
                    pending_auto_cancel_at: e.target.value === "own" ? time : null,
                  })
                }
                options={[
                  {
                    value: "company",
                    label: t("settings.workspace.autoCancelCompany", { time: companyTime }),
                  },
                  { value: "own", label: t("settings.workspace.autoCancelOwn") },
                ]}
              />
            </Field>
            {own ? (
              <div className="settings-inline">
                <Field id="wr-time" label={t("settings.workspace.autoCancelTime")}>
                  <Input
                    id="wr-time"
                    type="time"
                    disabled={!isOwner}
                    value={time}
                    onChange={(e) => setTime(e.target.value)}
                  />
                </Field>
                <ActionButton
                  doneLabel={false}
                  variant="secondary"
                  disabled={!isOwner || !/^\d{2}:\d{2}$/.test(time) || time === own}
                  onAction={() => onSave({ pending_auto_cancel_at: time })}
                >
                  {t("settings.workspace.save")}
                </ActionButton>
              </div>
            ) : null}
          </>
        ) : null}
        <Toggle
          label={t("settings.workspace.verification")}
          hint={t("settings.workspace.verificationHint")}
          checked={workspace.is_verification_required}
          onChange={(n) => void onSave({ is_verification_required: n })}
        />
        {!isOwner ? <p className="settings-note">{t("settings.workspace.ownerOnly")}</p> : null}
      </div>
    </Card>
  );
}

/**
 * What field staff must add to complete an order, and who works on it together (Phase 1 section 5.1,
 * DL-5920, DL-5921). The Super Admin's; the pay rules count for orders finished after the change.
 */
function ProofAndTeam({
  workspace,
  isOwner,
  onSave,
}: {
  workspace: Workspace;
  isOwner: boolean;
  onSave: (c: Partial<Workspace>) => Promise<void>;
}) {
  const saved = String(workspace.lead_worker_share_percent);
  const [percent, setPercent] = useState(saved);
  const isPercent = /^\d{1,3}$/.test(percent) && Number(percent) <= 100;
  return (
    <Card title={t("settings.workspace.teamTitle")}>
      <div className="settings-form settings-form--narrow">
        <Field
          id="wt-proof"
          label={t("settings.workspace.proof")}
          hint={t("settings.workspace.proofHint")}
        >
          <Select
            id="wt-proof"
            disabled={!isOwner}
            value={workspace.proof_of_delivery}
            onChange={(e) => void onSave({ proof_of_delivery: e.target.value as ProofRule })}
            options={proofRules.map((v) => ({
              value: v,
              label: t(`settings.workspace.proofRules.${v}`),
            }))}
          />
        </Field>
        <Toggle
          label={t("settings.workspace.team")}
          hint={t("settings.workspace.teamHint")}
          checked={workspace.is_team_allowed}
          disabled={!isOwner}
          onChange={(n) => void onSave({ is_team_allowed: n })}
        />
        {workspace.is_team_allowed ? (
          <>
            <Toggle
              label={t("settings.workspace.lead")}
              hint={t("settings.workspace.leadHint")}
              checked={workspace.is_lead_worker_used}
              disabled={!isOwner}
              onChange={(n) => void onSave({ is_lead_worker_used: n })}
            />
            {workspace.is_lead_worker_used ? (
              <div className="settings-inline">
                <Field
                  id="wt-percent"
                  label={t("settings.workspace.leadPercent")}
                  hint={t("settings.workspace.leadPercentHint")}
                  error={isPercent ? undefined : t("settings.workspace.leadPercentInvalid")}
                >
                  <Input
                    id="wt-percent"
                    inputMode="numeric"
                    maxLength={3}
                    disabled={!isOwner}
                    value={percent}
                    onChange={(e) => setPercent(e.target.value.trim())}
                  />
                </Field>
                <ActionButton
                  doneLabel={false}
                  variant="secondary"
                  disabled={!isOwner || !isPercent || Number(percent) === Number(saved)}
                  onAction={() => onSave({ lead_worker_share_percent: Number(percent) })}
                >
                  {t("settings.workspace.save")}
                </ActionButton>
              </div>
            ) : (
              <Field
                id="wt-split"
                label={t("settings.workspace.split")}
                hint={t("settings.workspace.splitHint")}
              >
                <Select
                  id="wt-split"
                  disabled={!isOwner}
                  value={workspace.team_split}
                  onChange={(e) => void onSave({ team_split: e.target.value as TeamSplit })}
                  options={teamSplits.map((v) => ({
                    value: v,
                    label: t(`settings.workspace.splits.${v}`),
                  }))}
                />
              </Field>
            )}
            <p className="settings-note">{t("settings.workspace.teamPayNote")}</p>
          </>
        ) : null}
        {!isOwner ? <p className="settings-note">{t("settings.workspace.ownerOnly")}</p> : null}
      </div>
    </Card>
  );
}
