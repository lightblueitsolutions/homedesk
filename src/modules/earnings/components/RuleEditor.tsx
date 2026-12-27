"use client";
import { keyedAnswer } from "@/core/idempotency/keyed";

import { useId, useState } from "react";
import { ActionButton, Button, Icon, Input, PageHeader, Toggle, ToggleList } from "@/core/ui";
import { t } from "@/core/i18n";
import { Field } from "@/modules/customers/components/Field";
import {
  draftProblems,
  nextTier,
  ruleArgs,
  type Basis,
  type EarningWindow,
  type EarningsErrorKey,
  type Options,
  type Preview,
  type RuleDraft,
  type Tier,
  type TierMeasure,
  type WhoEarns,
} from "../model";
import type { RulesActions } from "./RulesScreen";
import { EarningsErrors, useAction } from "./shared";
import { useFormats } from "@/core/regional/RegionalProvider";

/** One of 2 to 4 choices (Build Brief 3.1): segmented buttons, never radio dots or tick-boxes. */
function Segmented<T extends string>({
  value,
  options,
  onChange,
  label,
  disabled,
}: {
  value: T;
  options: Array<{ value: T; label: string }>;
  onChange: (v: T) => void;
  label: string;
  disabled?: boolean;
}) {
  const id = useId();
  return (
    <div className="earn-group">
      <span className="earn-label" id={id}>
        {label}
      </span>
      <div className="earn-seg" role="group" aria-labelledby={id}>
        {options.map((o) => (
          <button
            key={o.value}
            type="button"
            className="earn-seg__btn hd-focusable"
            aria-pressed={o.value === value}
            disabled={disabled}
            onClick={() => onChange(o.value)}
          >
            {o.label}
          </button>
        ))}
      </div>
    </div>
  );
}

const toggleIn = (list: string[], id: string, on: boolean) =>
  on ? Array.from(new Set([...list, id])) : list.filter((x) => x !== id);

/**
 * The rule editor (Phase 1 section 10.2) with its preview box. A rule that has made lines keeps its
 * money terms (DL-111): those fields are shown but cannot be changed.
 */
export function RuleEditor({
  initial,
  options,
  currency,
  actions,
  onClose,
}: {
  initial: RuleDraft;
  options: Options;
  currency: string;
  actions: RulesActions;
  onClose: (saved: boolean) => void;
}) {
  const [d, setD] = useState<RuleDraft>(initial);
  const [problems, setProblems] = useState<EarningsErrorKey[]>([]);
  const { busy, errors, run } = useAction();
  const locked = d.is_used;
  const recurring = d.basis === "plan_orders";
  const set = (patch: Partial<RuleDraft>) => setD((prev) => ({ ...prev, ...patch }));
  const setTier = (i: number, patch: Partial<Tier>) =>
    set({ tiers: d.tiers.map((x, j) => (j === i ? { ...x, ...patch } : x)) });

  const save = async () => {
    const p = draftProblems(d);
    setProblems(p);
    if (p.length) return;
    const r = await run(() => keyedAnswer(actions.save, "RuleEditor.save")(ruleArgs(d)));
    if (r) onClose(true);
  };

  return (
    <div className="app-stack earn-screen">
      <PageHeader
        title={d.rule_id ? t("earnings.editor.editTitle") : t("earnings.editor.newTitle")}
        breadcrumbs={[t("earnings.nav.group"), t("earnings.rules.title")]}
        actions={
          <Button variant="ghost" onClick={() => onClose(false)}>
            {t("earnings.common.back")}
          </Button>
        }
      />
      {locked ? <p className="earn-muted">{t("earnings.editor.usedNote")}</p> : null}

      <div className="earn-editor">
        <div className="earn-panel earn-form">
          <Field label={t("earnings.editor.name")} required>
            <Input
              value={d.rule_name}
              maxLength={80}
              onChange={(e) => set({ rule_name: e.target.value })}
            />
          </Field>

          <Segmented<"normal" | "recurring">
            label={t("earnings.editor.kind")}
            value={recurring ? "recurring" : "normal"}
            disabled={locked}
            onChange={(v) =>
              set(
                v === "recurring"
                  ? { basis: "plan_orders", who_earns: "plan_signer" }
                  : { basis: "flat_per_job", who_earns: "job_team" },
              )
            }
            options={[
              { value: "normal", label: t("earnings.editor.kindNormal") },
              { value: "recurring", label: t("earnings.editor.kindRecurring") },
            ]}
          />
          {recurring ? (
            <>
              <p className="earn-muted">{t("earnings.editor.recurringNote")}</p>
              <div className="earn-form__row">
                <Field label={t("earnings.editor.firstAmount")} required>
                  <Input
                    inputMode="decimal"
                    value={d.first_amount}
                    disabled={locked}
                    onChange={(e) => set({ first_amount: e.target.value })}
                  />
                </Field>
                <Field label={t("earnings.editor.laterAmount")} required>
                  <Input
                    inputMode="decimal"
                    value={d.later_amount}
                    disabled={locked}
                    onChange={(e) => set({ later_amount: e.target.value })}
                  />
                </Field>
              </div>
              <Segmented<EarningWindow>
                label={t("earnings.editor.window")}
                value={d.earning_window}
                disabled={locked}
                onChange={(v) => set({ earning_window: v })}
                options={[
                  { value: "12_months", label: t("earnings.window.12_months") },
                  { value: "plan", label: t("earnings.window.plan") },
                ]}
              />
            </>
          ) : null}

          <div className="earn-group">
            <span className="earn-label">{t("earnings.editor.workspaces")}</span>
            <ToggleList
              items={options.workspaces.map((w) => ({
                id: w.id,
                label: w.name,
                checked: d.workspace_ids.includes(w.id),
                disabled: locked,
              }))}
              showBulk={!locked}
              onChange={(id, on) => set({ workspace_ids: toggleIn(d.workspace_ids, id, on) })}
              onSetAll={(on) =>
                set({ workspace_ids: on ? options.workspaces.map((w) => w.id) : [] })
              }
            />
            {recurring ? null : <p className="earn-muted">{t("earnings.editor.teamNote")}</p>}
          </div>

          <div className="earn-group">
            <span className="earn-label">{t("earnings.editor.branches")}</span>
            <Toggle
              label={t("earnings.editor.allBranches")}
              checked={d.is_all_branches}
              disabled={locked}
              onChange={(on) => set({ is_all_branches: on })}
            />
            {!d.is_all_branches ? (
              <ToggleList
                items={options.branches.map((b) => ({
                  id: b.id,
                  label: b.name,
                  checked: d.branch_ids.includes(b.id),
                  disabled: locked,
                }))}
                showBulk={!locked}
                onChange={(id, on) => set({ branch_ids: toggleIn(d.branch_ids, id, on) })}
                onSetAll={(on) => set({ branch_ids: on ? options.branches.map((b) => b.id) : [] })}
              />
            ) : null}
          </div>

          {recurring ? null : (
            <Segmented<WhoEarns>
              label={t("earnings.editor.who")}
              value={d.who_earns}
              disabled={locked}
              onChange={(v) => set({ who_earns: v })}
              options={[
                { value: "job_team", label: t("earnings.who.job_team") },
                { value: "first_entry", label: t("earnings.who.first_entry") },
              ]}
            />
          )}

          <div className="earn-group">
            <span className="earn-label">{t("earnings.editor.roles")}</span>
            <Toggle
              label={t("earnings.editor.allRoles")}
              checked={d.is_all_roles}
              disabled={locked}
              onChange={(on) => set({ is_all_roles: on })}
            />
            {!d.is_all_roles ? (
              <ToggleList
                items={options.roles.map((r) => ({
                  id: r.id,
                  label: r.name,
                  checked: d.role_ids.includes(r.id),
                  disabled: locked,
                }))}
                showBulk={!locked}
                onChange={(id, on) => set({ role_ids: toggleIn(d.role_ids, id, on) })}
                onSetAll={(on) => set({ role_ids: on ? options.roles.map((r) => r.id) : [] })}
              />
            ) : null}
          </div>

          {recurring ? null : (
            <Segmented<Basis>
              label={t("earnings.editor.basis")}
              value={d.basis}
              disabled={locked}
              onChange={(v) => set({ basis: v })}
              options={[
                { value: "percent_of_sales", label: t("earnings.basis.percent_of_sales") },
                { value: "flat_per_job", label: t("earnings.basis.flat_per_job") },
                { value: "tiered", label: t("earnings.basis.tiered") },
              ]}
            />
          )}

          {d.basis === "percent_of_sales" ? (
            <Field label={t("earnings.editor.percent")} required>
              <Input
                inputMode="decimal"
                value={d.percent}
                disabled={locked}
                onChange={(e) => set({ percent: e.target.value })}
              />
            </Field>
          ) : null}
          {d.basis === "flat_per_job" ? (
            <Field label={t("earnings.editor.flatAmount")} required>
              <Input
                inputMode="decimal"
                value={d.flat_amount}
                disabled={locked}
                onChange={(e) => set({ flat_amount: e.target.value })}
              />
            </Field>
          ) : null}
          {d.basis === "tiered" ? (
            <div className="earn-group">
              <Segmented<TierMeasure>
                label={t("earnings.editor.tierMeasure")}
                value={d.tier_measure}
                disabled={locked}
                onChange={(v) => set({ tier_measure: v })}
                options={[
                  { value: "jobs_this_month", label: t("earnings.measure.jobs_this_month") },
                  { value: "sales_this_month", label: t("earnings.measure.sales_this_month") },
                ]}
              />
              <span className="earn-label">{t("earnings.editor.tiers")}</span>
              {d.tiers.map((tier, i) => (
                <div key={i} className="earn-tier">
                  <div className="earn-tier__title">
                    <span>{t("earnings.editor.tierN", { n: i + 1 })}</span>
                    {!locked && d.tiers.length > 1 ? (
                      <Button
                        variant="ghost"
                        size="sm"
                        title={t("earnings.editor.removeTier", { n: i + 1 })}
                        icon={<Icon name="x" size={16} />}
                        onClick={() => set({ tiers: d.tiers.filter((_, j) => j !== i) })}
                      />
                    ) : null}
                  </div>
                  <Field label={t("earnings.editor.tierFrom")}>
                    <Input
                      inputMode="decimal"
                      value={tier.from_value}
                      disabled={locked}
                      onChange={(e) => setTier(i, { from_value: e.target.value })}
                    />
                  </Field>
                  <Field label={t("earnings.editor.tierTo")}>
                    <Input
                      inputMode="decimal"
                      value={tier.to_value}
                      disabled={locked}
                      onChange={(e) => setTier(i, { to_value: e.target.value })}
                    />
                  </Field>
                  <Segmented<Tier["kind"]>
                    label={`${t("earnings.editor.tierPays")} ${i + 1}`}
                    value={tier.kind}
                    disabled={locked}
                    onChange={(v) => setTier(i, { kind: v })}
                    options={[
                      { value: "amount", label: t("earnings.editor.tierAmount") },
                      { value: "percent", label: t("earnings.editor.tierPercent") },
                    ]}
                  />
                  <Field label={t("earnings.editor.tierValue")}>
                    <Input
                      inputMode="decimal"
                      value={tier.kind === "amount" ? tier.tier_amount : tier.tier_percent}
                      disabled={locked}
                      onChange={(e) =>
                        setTier(
                          i,
                          tier.kind === "amount"
                            ? { tier_amount: e.target.value }
                            : { tier_percent: e.target.value },
                        )
                      }
                    />
                  </Field>
                </div>
              ))}
              {!locked && d.tiers.length < 20 ? (
                <div>
                  <Button
                    variant="secondary"
                    icon={<Icon name="plus" size={16} />}
                    onClick={() => set({ tiers: [...d.tiers, nextTier(d.tiers, d.tier_measure)] })}
                  >
                    {t("earnings.editor.addTier")}
                  </Button>
                </div>
              ) : null}
            </div>
          ) : null}

          <div className="earn-form__row">
            <Field label={t("earnings.editor.activeFrom")} required>
              <Input
                type="date"
                value={d.active_from}
                disabled={locked}
                onChange={(e) => set({ active_from: e.target.value })}
              />
            </Field>
            <Field label={t("earnings.editor.activeTo")}>
              <Input
                type="date"
                value={d.active_to}
                onChange={(e) => set({ active_to: e.target.value })}
              />
            </Field>
          </div>
          <Toggle
            label={t("earnings.editor.active")}
            checked={d.is_active}
            onChange={(on) => set({ is_active: on })}
          />

          <EarningsErrors errors={[...problems, ...errors.filter((e) => !problems.includes(e))]} />
          <div className="earn-actions">
            <ActionButton
              variant="primary"
              disabled={busy}
              onAction={() => save()}
              doneLabel={false}
            >
              {t("earnings.editor.save")}
            </ActionButton>
            <Button variant="ghost" onClick={() => onClose(false)}>
              {t("earnings.common.cancel")}
            </Button>
          </div>
        </div>

        <PreviewBox
          draft={d}
          currency={currency}
          preview={actions.preview}
          // A typed amount cannot know a job's set percentages; the box says it shows an equal split.
          percentShares={options.workspaces.some(
            (w) => d.workspace_ids.includes(w.id) && w.team_split === "set_percentages",
          )}
        />
      </div>
    </div>
  );
}

/** The preview box: a past job by number, or a typed amount and team size. */
function PreviewBox({
  draft,
  currency,
  preview,
  percentShares,
}: {
  draft: RuleDraft;
  currency: string;
  preview: RulesActions["preview"];
  percentShares: boolean;
}) {
  const formats = useFormats();
  const recurring = draft.basis === "plan_orders";
  const [chosen, setMode] = useState<"job" | "amount">("job");
  // An amount typed by hand belongs to no recurring order.
  const mode = recurring ? "job" : chosen;
  const [jobNumber, setJobNumber] = useState("");
  const [amount, setAmount] = useState("");
  const [team, setTeam] = useState("1");
  const [withLead, setWithLead] = useState(false);
  const [soFar, setSoFar] = useState("");
  const [result, setResult] = useState<Preview | null>(null);
  const { busy, errors, setErrors, run } = useAction(false);

  const show = async () => {
    const p = draftProblems(draft);
    if (p.length) {
      setErrors(p);
      setResult(null);
      return;
    }
    const r = await run(() =>
      preview({
        rule: ruleArgs(draft),
        jobNumber: mode === "job" ? jobNumber : "",
        amount: mode === "amount" ? amount || "0" : "0",
        teamSize: mode === "amount" ? Math.min(10, Math.max(1, Number(team) || 1)) : 1,
        withLead,
        monthSoFar: soFar,
      }),
    );
    setResult(r);
  };

  return (
    <aside className="earn-preview" aria-label={t("earnings.preview.title")}>
      <h2 className="earn-section__title">{t("earnings.preview.title")}</h2>
      <p className="earn-muted">{t("earnings.preview.hint")}</p>
      {recurring ? (
        <p className="earn-muted">{t("earnings.preview.recurringHint")}</p>
      ) : (
        <Segmented<"job" | "amount">
          label={t("earnings.preview.title")}
          value={mode}
          onChange={(v) => {
            setMode(v);
            setResult(null);
          }}
          options={[
            { value: "job", label: t("earnings.preview.byJob") },
            { value: "amount", label: t("earnings.preview.byAmount") },
          ]}
        />
      )}
      {mode === "job" ? (
        <Field label={t("earnings.preview.jobNumber")}>
          <Input value={jobNumber} maxLength={20} onChange={(e) => setJobNumber(e.target.value)} />
        </Field>
      ) : (
        <>
          <Field label={t("earnings.preview.amount")}>
            <Input inputMode="decimal" value={amount} onChange={(e) => setAmount(e.target.value)} />
          </Field>
          {draft.who_earns === "job_team" ? (
            <>
              <Field label={t("earnings.preview.teamSize")}>
                <Input
                  type="number"
                  min={1}
                  max={10}
                  inputMode="numeric"
                  value={team}
                  onChange={(e) => setTeam(e.target.value)}
                />
              </Field>
              {percentShares ? (
                <p className="earn-muted">{t("earnings.preview.equalShown")}</p>
              ) : null}
              <Toggle
                label={t("earnings.preview.withLead")}
                checked={withLead}
                onChange={setWithLead}
              />
            </>
          ) : null}
          {draft.basis === "tiered" ? (
            <Field label={t("earnings.preview.monthSoFar")}>
              <Input inputMode="decimal" value={soFar} onChange={(e) => setSoFar(e.target.value)} />
            </Field>
          ) : null}
        </>
      )}
      <div>
        <ActionButton
          busyLabel={t("core.feel.working")}
          variant="secondary"
          disabled={busy}
          onAction={() => show()}
          doneLabel={false}
        >
          {t("earnings.preview.run")}
        </ActionButton>
      </div>
      <EarningsErrors errors={errors} />
      {result ? (
        !result.applies ? (
          <p className="earn-muted" role="status">
            {t(`earnings.preview.reason.${result.reason ?? "not_found"}`)}
          </p>
        ) : (
          <div className="earn-section" role="status">
            <p className="earn-muted">
              {t("earnings.preview.sales", { amount: formats.money(result.sales ?? 0, currency) })}
            </p>
            {result.lines.length ? (
              <ul className="earn-list">
                {result.lines.map((l, i) => (
                  <li key={l.staff_id ?? i} className="earn-item">
                    <div className="earn-item__body">
                      <div className="earn-item__main">
                        <span className="earn-strong">
                          {l.staff_id ? l.label : t("earnings.preview.person", { n: i + 1 })}
                          {l.is_lead ? ` · ${t("earnings.preview.lead")}` : ""}
                        </span>
                        <span className="earn-amount">{formats.money(l.amount, currency)}</span>
                      </div>
                      <span className="earn-muted">
                        {[
                          Number(l.share_percent) < 100
                            ? t("earnings.preview.share", { percent: Number(l.share_percent) })
                            : null,
                          draft.basis === "tiered"
                            ? l.tier
                              ? t("earnings.preview.tier", { n: l.tier })
                              : t("earnings.preview.noTier")
                            : null,
                          l.place ? t(`earnings.place.${l.place}`) : null,
                        ]
                          .filter(Boolean)
                          .join(" · ")}
                      </span>
                    </div>
                  </li>
                ))}
              </ul>
            ) : (
              <p className="earn-muted">{t("earnings.preview.nobody")}</p>
            )}
          </div>
        )
      ) : null}
    </aside>
  );
}
