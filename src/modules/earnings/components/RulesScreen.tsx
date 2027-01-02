"use client";
import { keyedAnswer } from "@/core/idempotency/keyed";
import type { Formats } from "@/core/regional/bound";
import { useFormats } from "@/core/regional/RegionalProvider";
import type { WithKey } from "@/core/idempotency/keyed";

import { useState } from "react";
import { Badge, Button, Icon, PageHeader, SavedSignal, Toggle } from "@/core/ui";
import { t } from "@/core/i18n";
import { readOrSay } from "@/core/ui/no-connection";
import {
  draftFromRule,
  emptyDraft,
  type EarningsResult,
  type Leaver,
  type Options,
  type Preview,
  type RuleData,
  type RuleDraft,
  type RuleRow,
} from "../model";
import { RuleEditor } from "./RuleEditor";
import { LeaversSection, type ContinuePlanAction } from "./LeaversSection";
import { EarningsErrors, useAction } from "./shared";

export interface RulesActions {
  loadRule: (ruleId: string) => Promise<RuleData | null>;
  save: WithKey<(args: Record<string, unknown>) => Promise<EarningsResult<{ rule_id: string }>>>;
  setActive: WithKey<
    (input: { ruleId: string; isActive: boolean }) => Promise<EarningsResult<{ rule_id: string }>>
  >;
  continuePlan: ContinuePlanAction;
  preview: (input: {
    rule: Record<string, unknown>;
    jobNumber: string;
    amount: string;
    teamSize: number;
    withLead: boolean;
    monthSoFar: string;
  }) => Promise<EarningsResult<Preview>>;
}

/** One line that says what a rule pays. */
export function ruleSummary(
  r: Pick<
    RuleRow,
    | "basis"
    | "flat_amount"
    | "percent"
    | "tier_measure"
    | "first_amount"
    | "later_amount"
    | "earning_window"
  >,
  currency: string,
  formats: Formats,
) {
  if (r.basis === "flat_per_job")
    return t("earnings.rules.summaryFlat", { amount: formats.money(r.flat_amount, currency) });
  if (r.basis === "percent_of_sales")
    return t("earnings.rules.summaryPercent", { percent: Number(r.percent) });
  if (r.basis === "plan_orders")
    return t("earnings.rules.summaryRecurring", {
      first: formats.money(r.first_amount ?? 0, currency),
      later: formats.money(r.later_amount ?? 0, currency),
      window: t(`earnings.window.${r.earning_window ?? "12_months"}`).toLowerCase(),
    });
  return t("earnings.rules.summaryTiered", {
    measure: t(`earnings.measure.${r.tier_measure ?? "jobs_this_month"}`).toLowerCase(),
  });
}

/**
 * Incentive rules (Phase 1 section 10.1): the Owner lists, creates, edits and pauses rules. The
 * editor opens in place, with the preview box beside it on wide screens and below it on a phone.
 */
export function RulesScreen({
  rules,
  leavers = [],
  options,
  currency,
  actions,
}: {
  rules: RuleRow[] | null;
  /** Recurring orders whose signer left; empty for everyone but the Owner. */
  leavers?: Leaver[];
  options: Options | null;
  currency: string;
  actions: RulesActions;
}) {
  const formats = useFormats();
  const [draft, setDraft] = useState<RuleDraft | null>(null);
  const [saved, setSaved] = useState(false);
  const { busy, errors, run } = useAction();

  if (!rules || !options) {
    return (
      <div className="app-stack earn-screen">
        <PageHeader title={t("earnings.rules.title")} breadcrumbs={[t("earnings.nav.group")]} />
        <p className="earn-muted">{t("earnings.rules.notAllowed")}</p>
      </div>
    );
  }

  if (draft) {
    return (
      <RuleEditor
        initial={draft}
        options={options}
        currency={currency}
        actions={actions}
        onClose={(didSave) => {
          setDraft(null);
          setSaved(didSave);
        }}
      />
    );
  }

  const open = async (id: string) => {
    const r = await readOrSay(actions.loadRule(id));
    if (r) setDraft(draftFromRule(r));
  };

  return (
    <div className="app-stack earn-screen">
      <PageHeader
        title={t("earnings.rules.title")}
        meta={<span className="earn-muted">{t("earnings.rules.subtitle")}</span>}
        breadcrumbs={[t("earnings.nav.group")]}
        actions={
          <Button
            variant="primary"
            icon={<Icon name="plus" size={16} />}
            onClick={() => {
              setSaved(false);
              setDraft(emptyDraft(options.today));
            }}
          >
            {t("earnings.rules.new")}
          </Button>
        }
      />
      <SavedSignal show={saved} />
      <EarningsErrors errors={errors} />
      {rules.length ? (
        <ul className="earn-list">
          {rules.map((r) => (
            <li key={r.id} className="earn-rule">
              <div className="earn-rule__body">
                <button
                  type="button"
                  className="earn-rule__open hd-focusable"
                  onClick={() => void open(r.id)}
                >
                  {r.rule_name}
                </button>
                <span className="earn-muted">
                  {[
                    ruleSummary(r, currency, formats),
                    t(`earnings.who.${r.who_earns}`),
                    r.workspace_names.join(", "),
                    r.is_all_branches
                      ? t("earnings.rules.allBranches")
                      : t("earnings.rules.someBranches", { count: r.branch_count }),
                  ].join(" · ")}
                </span>
                <div className="earn-item__meta">
                  {r.is_active ? (
                    r.is_current ? (
                      <Badge tone="brand" glyph={<Icon name="check" size={12} />}>
                        {t("earnings.rules.active")}
                      </Badge>
                    ) : (
                      <Badge tone="warn" glyph={<Icon name="clock" size={12} />}>
                        {t("earnings.rules.notStarted")}
                      </Badge>
                    )
                  ) : (
                    <Badge tone="neutral" glyph={<Icon name="clock" size={12} />}>
                      {t("earnings.rules.paused")}
                    </Badge>
                  )}
                  {r.is_used ? (
                    <Badge tone="neutral" dot={false}>
                      {t("earnings.rules.used")}
                    </Badge>
                  ) : null}
                  <span className="earn-muted">
                    {r.active_to
                      ? t("earnings.rules.fromTo", {
                          from: formats.day(r.active_from),
                          to: formats.day(r.active_to),
                        })
                      : t("earnings.rules.from", { date: formats.day(r.active_from) })}
                    {" · "}
                    {t("earnings.rules.lines", { count: r.line_count })}
                  </span>
                </div>
              </div>
              <Toggle
                checked={r.is_active}
                disabled={busy}
                ariaLabel={t("earnings.rules.toggleLabel", { name: r.rule_name })}
                onChange={(next) =>
                  void run(() =>
                    keyedAnswer(
                      actions.setActive,
                      "RulesScreen.setActive",
                    )({ ruleId: r.id, isActive: next }),
                  )
                }
              />
            </li>
          ))}
        </ul>
      ) : (
        <p className="earn-muted">{t("earnings.rules.empty")}</p>
      )}
      {leavers.length ? (
        <LeaversSection leavers={leavers} today={options.today} action={actions.continuePlan} />
      ) : null}
    </div>
  );
}
