"use client";
import { keyed } from "@/core/idempotency/keyed";
import type { WithKey } from "@/core/idempotency/keyed";

import { useState } from "react";
import { Badge, Button, Icon, PageHeader, Toggle } from "@/core/ui";
import { t } from "@/core/i18n";
import { formatDate } from "@/modules/customers/components/format";
import { formatMoney } from "@/modules/money/model";
import {
  draftFromRule,
  emptyDraft,
  type EarningsResult,
  type Options,
  type Preview,
  type RuleData,
  type RuleDraft,
  type RuleRow,
} from "../model";
import { RuleEditor } from "./RuleEditor";
import { EarningsErrors, useAction } from "./shared";

export interface RulesActions {
  loadRule: (ruleId: string) => Promise<RuleData | null>;
  save: WithKey<(args: Record<string, unknown>) => Promise<EarningsResult<{ rule_id: string }>>>;
  setActive: WithKey<
    (input: { ruleId: string; isActive: boolean }) => Promise<EarningsResult<{ rule_id: string }>>
  >;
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
  r: Pick<RuleRow, "basis" | "flat_amount" | "percent" | "tier_measure">,
  currency: string,
) {
  if (r.basis === "flat_per_job")
    return t("earnings.rules.summaryFlat", { amount: formatMoney(r.flat_amount, currency) });
  if (r.basis === "percent_of_sales")
    return t("earnings.rules.summaryPercent", { percent: Number(r.percent) });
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
  options,
  currency,
  actions,
}: {
  rules: RuleRow[] | null;
  options: Options | null;
  currency: string;
  actions: RulesActions;
}) {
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
    const r = await actions.loadRule(id).catch(() => null);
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
      {saved ? (
        <p className="earn-ok" role="status">
          {t("earnings.editor.saved")}
        </p>
      ) : null}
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
                    ruleSummary(r, currency),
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
                          from: formatDate(r.active_from, "UTC"),
                          to: formatDate(r.active_to, "UTC"),
                        })
                      : t("earnings.rules.from", { date: formatDate(r.active_from, "UTC") })}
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
                  void run(() => keyed(actions.setActive)({ ruleId: r.id, isActive: next }))
                }
              />
            </li>
          ))}
        </ul>
      ) : (
        <p className="earn-muted">{t("earnings.rules.empty")}</p>
      )}
    </div>
  );
}
