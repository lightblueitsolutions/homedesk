"use client";

import { useRouter } from "next/navigation";
import { useState } from "react";
import { ActionButton, Badge, Button, Dialog, Input, Select, Toggle, toast } from "@/core/ui";
import { t } from "@/core/i18n";
import { keyed, type WithKey } from "@/core/idempotency/keyed";
import { Field } from "@/modules/customers/components/Field";
import {
  MOMENTS,
  actionsFor,
  neverComesUp,
  ruleInput,
  ruleProblems,
  type Moment,
  type NextStepError,
  type NextStepResult,
  type Rule,
  type RuleInput,
  type RuleWorkspace,
  type RulesPage,
  type StepAction,
} from "../model";
import { NextStepErrors } from "./NextStepErrors";
import "@/modules/complaints/ui/complaints.css";
import "./next-steps.css";

export interface RuleActions {
  saveRule: WithKey<(input: RuleInput) => Promise<NextStepResult>>;
  saveMustAnswer: WithKey<(workspaceId: string, on: boolean) => Promise<NextStepResult>>;
}

/** The Owner's suggestions, workspace by workspace, and whether an answer is needed there. */
export function NextStepRulesScreen({ page, actions }: { page: RulesPage; actions: RuleActions }) {
  // A workspace that is switched off takes no orders: it shows only while it still has rules.
  const places = page.workspaces.filter(
    (w) => w.is_active || page.rules.some((r) => r.workspace_id === w.id),
  );
  return (
    <div className="cmp ns-settings">
      <header>
        <h1 className="cmp-h2">{t("nextSteps.settings.title")}</h1>
        <p className="cmp-muted">{t("nextSteps.settings.hint")}</p>
      </header>
      {places.map((w) => (
        <Place key={w.id} workspace={w} page={page} actions={actions} />
      ))}
    </div>
  );
}

function Place({
  workspace: w,
  page,
  actions,
}: {
  workspace: RuleWorkspace;
  page: RulesPage;
  actions: RuleActions;
}) {
  const router = useRouter();
  const [form, setForm] = useState<RuleInput | null>(null);
  const [must, setMust] = useState(w.must_answer);
  const [busy, setBusy] = useState(false);
  const [errors, setErrors] = useState<NextStepError[]>([]);
  const rules = page.rules.filter((r) => r.workspace_id === w.id);
  const settle = (r: NextStepResult | null) => {
    if (r?.ok) {
      setErrors([]);
      toast.success(t("nextSteps.settings.saved"));
      router.refresh();
      return true;
    }
    setErrors(r ? r.errors : ["failed"]);
    return false;
  };
  const changeMust = async (on: boolean) => {
    setMust(on);
    setBusy(true);
    const ok = settle(
      await keyed(actions.saveMustAnswer, "Place.saveMustAnswer")(w.id, on).catch(() => null),
    );
    setBusy(false);
    if (!ok) setMust(!on);
  };
  const flip = async (r: Rule) => {
    settle(
      await keyed(
        actions.saveRule,
        "Place.saveRule",
      )({ ...ruleInput(r, w.id), active: !r.is_active }).catch(() => null),
    );
  };
  return (
    <section className="cmp-panel ns-place" aria-label={w.name}>
      <h2 className="cmp-h2">{w.name}</h2>
      {w.is_active ? null : <p className="cmp-muted">{t("nextSteps.settings.closedWorkspace")}</p>}
      <Toggle
        checked={must}
        disabled={busy}
        label={t("nextSteps.settings.mustAnswer")}
        hint={t("nextSteps.settings.mustAnswerHint")}
        onChange={(on) => void changeMust(on)}
      />
      {rules.length ? (
        <ul className="ns-rules">
          {rules.map((r) => {
            const never = neverComesUp(r, page);
            return (
              <li key={r.id} className="ns-rule">
                <div className="ns-rule__text">
                  <p className="ns-rule__name">
                    <span>{r.name}</span>
                    {r.is_active ? null : (
                      <Badge tone="neutral" dot={false}>
                        {t("nextSteps.settings.off")}
                      </Badge>
                    )}
                  </p>
                  <p>{r.suggestion_text}</p>
                  <p className="cmp-muted">
                    {t(`nextSteps.moments.${r.shown_after}`)} · {t(`nextSteps.actions.${r.action}`)}
                  </p>
                  {never ? <p className="ns-never">{t(`nextSteps.never.${never}`)}</p> : null}
                </div>
                <div className="ns-rule__buttons">
                  <Button
                    variant="secondary"
                    aria-label={t("nextSteps.settings.editNamed", { name: r.name })}
                    onClick={() => setForm(ruleInput(r, w.id))}
                  >
                    {t("nextSteps.settings.edit")}
                  </Button>
                  <ActionButton
                    variant="ghost"
                    doneLabel={false}
                    aria-label={t(
                      r.is_active
                        ? "nextSteps.settings.switchOffNamed"
                        : "nextSteps.settings.switchOnNamed",
                      { name: r.name },
                    )}
                    onAction={() => flip(r)}
                  >
                    {t(
                      r.is_active ? "nextSteps.settings.switchOff" : "nextSteps.settings.switchOn",
                    )}
                  </ActionButton>
                </div>
              </li>
            );
          })}
        </ul>
      ) : (
        <p className="cmp-muted">{t("nextSteps.settings.empty")}</p>
      )}
      <NextStepErrors errors={errors} rule />
      <div className="cmp-actions cmp-actions--start">
        <Button variant="secondary" onClick={() => setForm(ruleInput(null, w.id))}>
          {t("nextSteps.settings.add")}
        </Button>
      </div>
      {form ? (
        <RuleForm
          start={form}
          place={w.name}
          page={page}
          save={actions.saveRule}
          onClose={() => setForm(null)}
          onSaved={() => {
            setForm(null);
            settle({ ok: true });
          }}
        />
      ) : null}
    </section>
  );
}

function RuleForm({
  start,
  place,
  page,
  save,
  onClose,
  onSaved,
}: {
  start: RuleInput;
  place: string;
  page: RulesPage;
  save: RuleActions["saveRule"];
  onClose: () => void;
  onSaved: () => void;
}) {
  const [input, setInput] = useState(start);
  const [errors, setErrors] = useState<NextStepError[]>([]);
  const set = (patch: Partial<RuleInput>) => setInput((i) => ({ ...i, ...patch }));
  const templates = page.templates.filter((m) => m.workspace_id === input.workspaceId);
  const choose = { value: "", label: t("nextSteps.fields.choose") };
  const submit = async () => {
    const problems = ruleProblems(input);
    setErrors(problems);
    if (problems.length) return;
    const r = await keyed(
      save,
      "RuleForm.save",
    )({
      ...input,
      name: input.name.trim(),
      text: input.text.trim(),
    }).catch(() => ({ ok: false, errors: ["failed"] }) as NextStepResult);
    if (r.ok) onSaved();
    else setErrors(r.errors);
  };
  return (
    <Dialog
      open
      title={
        start.id
          ? t("nextSteps.settings.editTitle")
          : t("nextSteps.settings.addTitle", { name: place })
      }
      onClose={onClose}
      footer={
        <div className="cmp-actions">
          <Button variant="ghost" onClick={onClose}>
            {t("nextSteps.settings.cancel")}
          </Button>
          <ActionButton variant="primary" doneLabel={false} onAction={submit}>
            {t("nextSteps.settings.save")}
          </ActionButton>
        </div>
      }
    >
      <div className="ns-form">
        <Field label={t("nextSteps.fields.name")} hint={t("nextSteps.fields.nameHint")} required>
          <Input
            value={input.name}
            maxLength={80}
            onChange={(e) => set({ name: e.target.value })}
          />
        </Field>
        <Field label={t("nextSteps.fields.shownAfter")} required>
          <Select
            value={input.shownAfter}
            onChange={(e) => set({ shownAfter: e.target.value as Moment })}
            options={MOMENTS.filter(
              (m) => m !== "plan_expired" || page.modules.recurring || m === start.shownAfter,
            ).map((m) => ({ value: m, label: t(`nextSteps.moments.${m}`) }))}
          />
        </Field>
        <Field label={t("nextSteps.fields.text")} hint={t("nextSteps.fields.textHint")} required>
          <textarea
            className="cmp-textarea"
            rows={2}
            maxLength={300}
            value={input.text}
            onChange={(e) => set({ text: e.target.value })}
          />
        </Field>
        {input.shownAfter === "rating_received" ? (
          <p className="cmp-notice">{t("nextSteps.fields.ratingNote")}</p>
        ) : null}
        <Field label={t("nextSteps.fields.action")} required>
          <Select
            value={input.action}
            onChange={(e) => set({ action: e.target.value as StepAction })}
            options={actionsFor(page.modules, input.shownAfter, input.action).map((a) => ({
              value: a,
              label: t(`nextSteps.actions.${a}`),
            }))}
          />
        </Field>
        {input.action === "new_first_entry" ? (
          <Field label={t("nextSteps.fields.actionWorkspace")} required>
            <Select
              value={input.actionWorkspaceId}
              onChange={(e) => set({ actionWorkspaceId: e.target.value })}
              options={[
                choose,
                ...page.workspaces
                  .filter((w) => w.is_active || w.id === start.actionWorkspaceId)
                  .map((w) => ({ value: w.id, label: w.name })),
              ]}
            />
          </Field>
        ) : null}
        {input.action === "send_template" ? (
          templates.length ? (
            <Field label={t("nextSteps.fields.template")} required>
              <Select
                value={input.actionTemplateId}
                onChange={(e) => set({ actionTemplateId: e.target.value })}
                options={[choose, ...templates.map((m) => ({ value: m.id, label: m.name }))]}
              />
            </Field>
          ) : (
            <p className="cmp-notice">{t("nextSteps.fields.noTemplates")}</p>
          )
        ) : null}
        <Toggle
          checked={input.onlyWithoutPlan}
          label={t("nextSteps.fields.onlyWithout")}
          hint={t("nextSteps.fields.onlyWithoutHint")}
          onChange={(onlyWithoutPlan) => set({ onlyWithoutPlan })}
        />
        <Toggle
          checked={input.active}
          label={t("nextSteps.fields.active")}
          onChange={(active) => set({ active })}
        />
        <NextStepErrors errors={errors} rule />
      </div>
    </Dialog>
  );
}
