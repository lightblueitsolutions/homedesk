"use client";
import { keyedAnswer } from "@/core/idempotency/keyed";
import type { WithKey } from "@/core/idempotency/keyed";

import { useState } from "react";
import { ActionButton, Button, Icon, Input, PageHeader, Select, Toggle } from "@/core/ui";
import { t } from "@/core/i18n";
import { Field } from "@/modules/customers/components/Field";
import {
  draftProblems,
  newRule,
  profileArgs,
  rulesArgs,
  RULE_TYPES,
  visibleFields,
  type DriverPayErrorKey,
  type DriverPayResult,
  type Preview,
  type ProfileDraft,
  type RuleDraft,
  type RuleField,
  type RuleType,
} from "../model";
import { DriverPayErrors, Segmented, useAction } from "./shared";
import { useFormats } from "@/core/regional/RegionalProvider";

export interface ProfileEditorActions {
  save: WithKey<
    (args: Record<string, unknown>) => Promise<DriverPayResult<{ profile_id: string }>>
  >;
  preview: (input: {
    rules: Array<Record<string, string>>;
    tipsPassThrough: boolean;
    distance: string;
    orderValue: string;
    deliveryFee: string;
    tip: string;
  }) => Promise<DriverPayResult<Preview>>;
}

/**
 * The payment profile editor (Phase 2 section 8.2) with its live preview. Every rule is optional and
 * the rules add together. Saving changes the profile for lines made from now on; lines already made
 * keep the rules they were made with (DL-772).
 */
export function ProfileEditor({
  initial,
  currency,
  actions,
  onClose,
}: {
  initial: ProfileDraft;
  currency: string;
  actions: ProfileEditorActions;
  onClose: (saved: boolean) => void;
}) {
  const [d, setD] = useState<ProfileDraft>(initial);
  const [problems, setProblems] = useState<DriverPayErrorKey[]>([]);
  const { busy, errors, run } = useAction();
  const set = (patch: Partial<ProfileDraft>) => setD((prev) => ({ ...prev, ...patch }));
  const setRule = (key: string, patch: Partial<RuleDraft>) =>
    set({ rules: d.rules.map((r) => (r.key === key ? { ...r, ...patch } : r)) });
  const setValue = (r: RuleDraft, f: RuleField, v: string) =>
    setRule(r.key, { values: { ...r.values, [f]: v } });

  const save = async () => {
    const p = draftProblems(d);
    setProblems(p);
    if (p.length) return;
    const r = await run(() => keyedAnswer(actions.save, "ProfileEditor.save")(profileArgs(d)));
    if (r) onClose(true);
  };

  return (
    <div className="app-stack earn-screen">
      <PageHeader
        title={d.profile_id ? t("driverPay.editor.editTitle") : t("driverPay.editor.newTitle")}
        breadcrumbs={[t("earnings.nav.group"), t("driverPay.profiles.title")]}
        actions={
          <Button variant="ghost" onClick={() => onClose(false)}>
            {t("driverPay.common.back")}
          </Button>
        }
      />
      {d.profile_id ? <p className="earn-muted">{t("driverPay.editor.futureNote")}</p> : null}

      <div className="earn-editor">
        <div className="earn-panel earn-form">
          <Field label={t("driverPay.editor.name")} required>
            <Input value={d.name} maxLength={80} onChange={(e) => set({ name: e.target.value })} />
          </Field>
          <Toggle
            label={t("driverPay.editor.tips")}
            hint={t("driverPay.editor.tipsHint")}
            checked={d.is_tips_pass_through}
            onChange={(on) => set({ is_tips_pass_through: on })}
          />
          <Toggle
            label={t("driverPay.editor.fullTime")}
            hint={t("driverPay.editor.fullTimeHint")}
            checked={d.is_full_time}
            onChange={(on) => set({ is_full_time: on })}
          />

          <span className="earn-label">{t("driverPay.editor.rules")}</span>
          <p className="earn-muted">{t("driverPay.editor.rulesHint")}</p>
          {d.rules.map((r, i) => (
            <div key={r.key} className="earn-tier">
              <div className="earn-tier__title">
                <span>{t("driverPay.editor.ruleN", { n: i + 1 })}</span>
                {d.rules.length > 1 ? (
                  <Button
                    variant="ghost"
                    size="sm"
                    title={t("driverPay.editor.removeRule", { n: i + 1 })}
                    icon={<Icon name="x" size={16} />}
                    onClick={() => set({ rules: d.rules.filter((x) => x.key !== r.key) })}
                  />
                ) : null}
              </div>
              <Field label={t("driverPay.editor.ruleType")}>
                <Select
                  value={r.rule_type}
                  onChange={(e) => setRule(r.key, { rule_type: e.target.value as RuleType })}
                  options={RULE_TYPES.map((type) => ({
                    value: type,
                    label: t(`driverPay.ruleType.${type}`),
                  }))}
                />
              </Field>
              {r.rule_type === "order_value_band" ? (
                <Segmented<"amount" | "percent">
                  label={t("driverPay.editor.bandPays")}
                  value={r.pays}
                  onChange={(v) => setRule(r.key, { pays: v })}
                  options={[
                    { value: "amount", label: t("driverPay.editor.payAmount") },
                    { value: "percent", label: t("driverPay.editor.payPercent") },
                  ]}
                />
              ) : null}
              {visibleFields(r).map((f) => (
                <Field
                  key={f}
                  label={t(`driverPay.field.${f}`)}
                  required={!(f === "to_km" || f === "to_value")}
                >
                  <Input
                    inputMode="decimal"
                    value={r.values[f]}
                    maxLength={12}
                    onChange={(e) => setValue(r, f, e.target.value)}
                  />
                </Field>
              ))}
              {r.rule_type === "full_time_fixed" ? (
                <p className="earn-muted">{t("driverPay.editor.fullTimeRuleHint")}</p>
              ) : null}
            </div>
          ))}
          {d.rules.length < 30 ? (
            <div>
              <Button
                variant="secondary"
                icon={<Icon name="plus" size={16} />}
                onClick={() => set({ rules: [...d.rules, newRule()] })}
              >
                {t("driverPay.editor.addRule")}
              </Button>
            </div>
          ) : null}

          <DriverPayErrors errors={[...problems, ...errors.filter((e) => !problems.includes(e))]} />
          <div className="earn-actions">
            <ActionButton
              variant="primary"
              disabled={busy}
              onAction={() => save()}
              doneLabel={false}
            >
              {t("driverPay.editor.save")}
            </ActionButton>
            <Button variant="ghost" onClick={() => onClose(false)}>
              {t("driverPay.common.cancel")}
            </Button>
          </div>
        </div>

        <PreviewBox draft={d} currency={currency} preview={actions.preview} />
      </div>
    </div>
  );
}

/** The preview box: type a distance, order value, delivery fee and tip; see the payout (8.1). */
function PreviewBox({
  draft,
  currency,
  preview,
}: {
  draft: ProfileDraft;
  currency: string;
  preview: ProfileEditorActions["preview"];
}) {
  const formats = useFormats();
  const [distance, setDistance] = useState("");
  const [orderValue, setOrderValue] = useState("");
  const [fee, setFee] = useState("");
  const [tip, setTip] = useState("");
  const [result, setResult] = useState<Preview | null>(null);
  const { busy, errors, setErrors, run } = useAction(false);

  const show = async () => {
    const p = draftProblems({ ...draft, name: draft.name.trim() || "--" });
    if (p.length) {
      setErrors(p);
      setResult(null);
      return;
    }
    const r = await run(() =>
      preview({
        rules: rulesArgs(draft.rules),
        tipsPassThrough: draft.is_tips_pass_through,
        distance,
        orderValue,
        deliveryFee: fee,
        tip,
      }),
    );
    setResult(r);
  };

  return (
    <aside className="earn-preview" aria-label={t("driverPay.preview.title")}>
      <h2 className="earn-section__title">{t("driverPay.preview.title")}</h2>
      <p className="earn-muted">{t("driverPay.preview.hint")}</p>
      <Field label={t("driverPay.preview.distance")}>
        <Input
          inputMode="decimal"
          value={distance}
          maxLength={10}
          onChange={(e) => setDistance(e.target.value)}
        />
      </Field>
      <Field label={t("driverPay.preview.orderValue")}>
        <Input
          inputMode="decimal"
          value={orderValue}
          maxLength={12}
          onChange={(e) => setOrderValue(e.target.value)}
        />
      </Field>
      <Field label={t("driverPay.preview.deliveryFee")}>
        <Input
          inputMode="decimal"
          value={fee}
          maxLength={12}
          onChange={(e) => setFee(e.target.value)}
        />
      </Field>
      <Field label={t("driverPay.preview.tip")}>
        <Input
          inputMode="decimal"
          value={tip}
          maxLength={12}
          onChange={(e) => setTip(e.target.value)}
        />
      </Field>
      <div>
        <ActionButton
          busyLabel={t("core.feel.working")}
          variant="secondary"
          disabled={busy}
          onAction={() => show()}
          doneLabel={false}
        >
          {t("driverPay.preview.show")}
        </ActionButton>
      </div>
      <DriverPayErrors errors={errors} />
      {result ? (
        <div role="status">
          <p className="earn-strong">
            {t("driverPay.preview.payout", {
              amount: formats.money(result.payout_amount, currency),
            })}
          </p>
          <ul className="earn-list">
            {result.parts.map((p, i) => (
              <li key={i} className="earn-muted">
                {t("driverPay.preview.part", {
                  rule: t(`driverPay.ruleType.${p.rule_type}`),
                  amount: formats.money(p.amount, currency),
                })}
              </li>
            ))}
            {Number(result.tip_amount) > 0 ? (
              <li className="earn-muted">
                {t("driverPay.preview.tipPart", {
                  amount: formats.money(result.tip_amount, currency),
                })}
              </li>
            ) : null}
          </ul>
          {!result.is_distance_known ? (
            <p className="earn-muted">{t("driverPay.preview.noDistance")}</p>
          ) : null}
        </div>
      ) : null}
    </aside>
  );
}
