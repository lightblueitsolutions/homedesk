"use client";
import { keyedAnswer } from "@/core/idempotency/keyed";
import type { WithKey } from "@/core/idempotency/keyed";

import { useMemo, useState } from "react";
import {
  ActionButton,
  Button,
  Dialog,
  Input,
  PageHeader,
  RowToggle,
  Select,
  SelectAllToggle,
} from "@/core/ui";
import { t } from "@/core/i18n";
import { useChoice } from "@/core/ui/use-choice";
import { Field } from "@/modules/customers/components/Field";
import {
  actionable,
  LINE_FILTERS,
  payable,
  type EarningsResult,
  type Line,
  type LineFilter,
  type LineFilters,
  type LinesPage,
  type SettlePreview,
} from "../model";
import {
  CorrectDialog,
  DecideDialog,
  SettleDialog,
  type CorrectAction,
  type DecideAction,
  type SettleAction,
} from "./LineDialogs";
import { EarningsErrors, LineRow, TotalsGrid, useAction } from "./shared";

export interface LinesActions {
  load: (filters: {
    status: LineFilter | null;
    staffId: string | null;
    month: string | null;
    branchId: string | null;
  }) => Promise<LinesPage | null>;
  approve: WithKey<(lineIds: string[]) => Promise<EarningsResult<{ count: number }>>>;
  reject: WithKey<
    (input: { lineIds: string[]; reason: string }) => Promise<EarningsResult<{ count: number }>>
  >;
  settle: SettleAction;
  previewSettle: (lineIds: string[]) => Promise<SettlePreview | null>;
  decide: DecideAction;
  correct: CorrectAction;
}

/**
 * Incentive lines (Phase 1 section 10.1): for the Owner, branch managers (their branches), approvers
 * and the people who mark incentives settled. Filters by person, status, month and branch; a toggle
 * at the start of each row selects it for Approve, Reject or Mark settled. A disputed line has its own
 * button to decide it, and a paid line one to correct it.
 */
export function LinesScreen({
  initial,
  initialFilters,
  currency,
  actions,
}: {
  initial: LinesPage | null;
  initialFilters: LineFilters;
  currency: string;
  actions: LinesActions;
}) {
  const [page, setPage] = useState(initial);
  const { choice: filters, now, read } = useChoice<LineFilters>(initialFilters);
  const [selected, setSelected] = useState<Set<string>>(new Set());
  const [dialog, setDialog] = useState<null | "reject" | "settle">(null);
  const [one, setOne] = useState<null | { what: "decide" | "correct"; line: Line }>(null);
  const [text, setText] = useState("");
  const [done, setDone] = useState<number | null>(null);
  const { busy, errors, setErrors, run } = useAction(false);

  const reload = async (next: LineFilters) => {
    setSelected(new Set());
    // Without an answer the old rows stay, under the filters they were read with.
    const got = await read(next, () => actions.load(next));
    if (got) setPage(got);
  };

  const lines = useMemo(() => page?.lines ?? [], [page]);
  const decidable = actionable(lines, selected, "decide");
  const settleable = payable(lines, selected);
  const selectable = lines.filter((l) => l.can_decide || l.can_settle || l.held_by_dispute);
  const allOn = selectable.length > 0 && selectable.every((l) => selected.has(l.id));

  const finish = async (count: number | undefined) => {
    setDialog(null);
    setText("");
    setDone(count ?? 0);
    await reload(now());
  };
  const finishOne = async () => {
    setOne(null);
    setDone(1);
    await reload(now());
  };

  if (!page) {
    return (
      <div className="app-stack earn-screen">
        <PageHeader title={t("earnings.lines.title")} breadcrumbs={[t("earnings.nav.group")]} />
        <p className="earn-muted">{t("earnings.lines.notAllowed")}</p>
      </div>
    );
  }

  return (
    <div className="app-stack earn-screen">
      <PageHeader
        title={t("earnings.lines.title")}
        meta={<span className="earn-muted">{t("earnings.lines.subtitle")}</span>}
        breadcrumbs={[t("earnings.nav.group")]}
      />

      <div className="earn-filters">
        <Field label={t("earnings.common.status")}>
          <Select
            value={filters.status ?? ""}
            onChange={(e) =>
              void reload({ ...now(), status: (e.target.value || null) as LineFilter | null })
            }
            options={[
              { value: "", label: t("earnings.common.all") },
              ...LINE_FILTERS.map((s) => ({
                value: s,
                label: s === "disputed" ? t("earnings.lines.disputed") : t(`earnings.status.${s}`),
              })),
            ]}
          />
        </Field>
        <Field label={t("earnings.common.person")}>
          <Select
            value={filters.staffId ?? ""}
            onChange={(e) => void reload({ ...now(), staffId: e.target.value || null })}
            options={[
              { value: "", label: t("earnings.common.all") },
              ...page.people.map((p) => ({ value: p.id, label: p.name })),
            ]}
          />
        </Field>
        <Field label={t("earnings.common.month")}>
          <Input
            type="month"
            value={filters.month ?? ""}
            onChange={(e) => void reload({ ...now(), month: e.target.value || null })}
          />
        </Field>
        {page.branches.length > 1 ? (
          <Field label={t("earnings.common.branch")}>
            <Select
              value={filters.branchId ?? ""}
              onChange={(e) => void reload({ ...now(), branchId: e.target.value || null })}
              options={[
                { value: "", label: t("earnings.common.all") },
                ...page.branches.map((b) => ({ value: b.id, label: b.name })),
              ]}
            />
          </Field>
        ) : null}
      </div>

      <TotalsGrid totals={page.totals} currency={currency} />
      {page.totals.disputed_count ? (
        <p className="earn-strong">
          {t("earnings.lines.disputedCount", { count: page.totals.disputed_count })}
        </p>
      ) : null}
      <EarningsErrors errors={errors} />
      {done !== null ? (
        <p className="earn-ok" role="status">
          {t("earnings.lines.done", { count: done })}
        </p>
      ) : null}
      {page.is_truncated ? <p className="earn-muted">{t("earnings.lines.truncated")}</p> : null}

      {lines.length ? (
        <>
          {selectable.length ? (
            <div className="earn-head-row">
              <SelectAllToggle
                checked={allOn}
                onChange={(on) => setSelected(new Set(on ? selectable.map((l) => l.id) : []))}
              />
              <span className="earn-muted">
                {t("earnings.lines.selected", { count: selected.size })}
              </span>
            </div>
          ) : null}
          <ul className="earn-list">
            {lines.map((l) => (
              <LineRow
                key={l.id}
                line={l}
                currency={currency}
                showPerson
                actions={
                  l.can_decide_dispute ? (
                    <Button
                      variant="secondary"
                      size="sm"
                      onClick={() => setOne({ what: "decide", line: l })}
                    >
                      {t("earnings.lines.decideDispute")}
                    </Button>
                  ) : l.can_correct ? (
                    <Button
                      variant="secondary"
                      size="sm"
                      onClick={() => setOne({ what: "correct", line: l })}
                    >
                      {t("earnings.lines.correct")}
                    </Button>
                  ) : undefined
                }
                lead={
                  l.can_decide || l.can_settle || l.held_by_dispute ? (
                    <RowToggle
                      checked={selected.has(l.id)}
                      rowLabel={`${l.staff_name ?? ""} ${l.job_number}`}
                      onChange={(on) => {
                        const next = new Set(selected);
                        if (on) next.add(l.id);
                        else next.delete(l.id);
                        setSelected(next);
                        setDone(null);
                      }}
                    />
                  ) : undefined
                }
              />
            ))}
          </ul>
        </>
      ) : (
        <p className="earn-muted">{t("earnings.lines.empty")}</p>
      )}

      {selected.size ? (
        <div className="earn-bulk">
          <span className="earn-strong">
            {t("earnings.lines.selected", { count: selected.size })}
          </span>
          <div className="earn-actions">
            {page.can_approve ? (
              <>
                <ActionButton
                  busyLabel={t("core.feel.working")}
                  variant="primary"
                  disabled={busy || !decidable.length}
                  onAction={async () => {
                    const r = await run(() =>
                      keyedAnswer(
                        actions.approve,
                        "LinesScreen.approve",
                      )(decidable.map((l) => l.id)),
                    );
                    if (r) await finish(r.count);
                  }}
                  doneLabel={false}
                >
                  {t("earnings.lines.approve")}
                </ActionButton>
                <Button
                  variant="danger"
                  disabled={busy || !decidable.length}
                  onClick={() => {
                    setErrors([]);
                    setDialog("reject");
                  }}
                >
                  {t("earnings.lines.reject")}
                </Button>
              </>
            ) : null}
            {page.can_settle ? (
              <Button
                variant="secondary"
                disabled={busy || !settleable.some((l) => l.can_settle)}
                onClick={() => {
                  setErrors([]);
                  setDialog("settle");
                }}
              >
                {t("earnings.lines.settle")}
              </Button>
            ) : null}
          </div>
        </div>
      ) : null}

      <Dialog
        open={dialog === "reject"}
        title={t("earnings.lines.rejectTitle")}
        description={t("earnings.lines.rejectHint")}
        onClose={() => setDialog(null)}
        footer={
          <div className="earn-actions">
            <Button variant="ghost" onClick={() => setDialog(null)}>
              {t("earnings.common.cancel")}
            </Button>
            <ActionButton
              busyLabel={t("core.feel.working")}
              variant="danger"
              disabled={busy || !text.trim()}
              onAction={async () => {
                const r = await run(() =>
                  keyedAnswer(
                    actions.reject,
                    "LinesScreen.reject",
                  )({
                    lineIds: decidable.map((l) => l.id),
                    reason: text,
                  }),
                );
                if (r) await finish(r.count);
              }}
              doneLabel={false}
            >
              {t("earnings.lines.reject")}
            </ActionButton>
          </div>
        }
      >
        <Field label={t("earnings.common.reason")} required>
          <Input value={text} maxLength={300} onChange={(e) => setText(e.target.value)} />
        </Field>
        {decidable.some((l) => l.amount < 0) && !page.may_pay_raised ? (
          <p className="earn-muted">{t("earnings.lines.raisesHint")}</p>
        ) : null}
        <EarningsErrors errors={errors} />
      </Dialog>

      {dialog === "settle" ? (
        <SettleDialog
          lines={settleable}
          currency={currency}
          preview={actions.previewSettle}
          settle={actions.settle}
          onClose={() => setDialog(null)}
          onDone={finish}
        />
      ) : null}
      {one?.what === "decide" ? (
        <DecideDialog
          line={one.line}
          currency={currency}
          decide={actions.decide}
          mayPayRaised={page.may_pay_raised}
          onClose={() => setOne(null)}
          onDone={finishOne}
        />
      ) : null}
      {one?.what === "correct" ? (
        <CorrectDialog
          line={one.line}
          currency={currency}
          correct={actions.correct}
          mayPayRaised={page.may_pay_raised}
          onClose={() => setOne(null)}
          onDone={finishOne}
        />
      ) : null}
    </div>
  );
}
