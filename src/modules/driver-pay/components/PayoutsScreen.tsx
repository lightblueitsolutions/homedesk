"use client";
import { keyedAnswer } from "@/core/idempotency/keyed";
import type { WithKey } from "@/core/idempotency/keyed";

import Link from "next/link";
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
import { HeldFields } from "@/core/ui/held-fields";
import { Field } from "@/modules/customers/components/Field";
import {
  movable,
  PAYOUT_STATUSES,
  totalsByDriver,
  type DriverPayResult,
  type PayoutFilters,
  type PayoutLine,
  type PayoutsPage,
  type PayoutStatus,
} from "../model";
import { DriverPayErrors, PayoutRow, Segmented, useAction } from "./shared";
import { useFormats } from "@/core/regional/RegionalProvider";

export interface PayoutsActions {
  load: (filters: PayoutFilters) => Promise<PayoutsPage | null>;
  approve: WithKey<(ids: string[]) => Promise<DriverPayResult<{ count: number }>>>;
  settle: WithKey<(ids: string[]) => Promise<DriverPayResult<{ count: number }>>>;
  override: WithKey<
    (input: {
      payoutId: string;
      amount: string;
      reason: string;
    }) => Promise<DriverPayResult<{ id: string }>>
  >;
  correct: (input: {
    payoutId: string;
    direction: "plus" | "minus";
    amount: string;
    reason: string;
    requestKey: string;
  }) => Promise<DriverPayResult<{ id: string }>>;
}

type Edit =
  | { kind: "override"; line: PayoutLine }
  | { kind: "correct"; line: PayoutLine }
  | { kind: "settle" }
  | null;

/**
 * Driver payouts (Phase 2 section 8.1): payout lines per driver, newest first, with their status.
 * A toggle at the start of a row selects it to approve or mark settled. The desk changes a line's
 * amount (with a reason) before it is approved; after that a line changes only by a correction.
 */
export function PayoutsScreen({
  initial,
  initialFilters,
  currency,
  actions,
}: {
  initial: PayoutsPage | null;
  initialFilters: PayoutFilters;
  currency: string;
  actions: PayoutsActions;
}) {
  const formats = useFormats();
  const [page, setPage] = useState(initial);
  const { choice: filters, now, read } = useChoice<PayoutFilters>(initialFilters);
  const [selected, setSelected] = useState<Set<string>>(new Set());
  const [edit, setEdit] = useState<Edit>(null);
  const [amount, setAmount] = useState("");
  const [reason, setReason] = useState("");
  const [done, setDone] = useState<number | null>(null);
  const { busy, errors, setErrors, run } = useAction(false);

  const reload = async (next: PayoutFilters) => {
    setSelected(new Set());
    // Without an answer the old rows stay, under the filters they were read with.
    const got = await read(next, () => actions.load(next));
    if (got) setPage(got);
  };

  const lines = useMemo(() => page?.lines ?? [], [page]);
  const approvable = movable(lines, selected, "approved");
  const settleable = movable(lines, selected, "settled");
  const selectable = lines.filter((l) => l.can_settle && l.status !== "settled");
  const allOn = selectable.length > 0 && selectable.every((l) => selected.has(l.id));
  const totals = PAYOUT_STATUSES.map((s) => ({
    status: s,
    amount: lines
      .filter((l) => l.status === s)
      .reduce((sum, l) => Math.round((sum + Number(l.payout_amount)) * 100) / 100, 0),
  }));

  const openEdit = (e: Edit) => {
    setErrors([]);
    setAmount("");
    setReason("");
    setEdit(e);
  };
  const finish = async (count: number) => {
    setEdit(null);
    setDone(count);
    await reload(now());
  };

  if (!page) {
    return (
      <div className="app-stack earn-screen">
        <PageHeader title={t("driverPay.payouts.title")} breadcrumbs={[t("earnings.nav.group")]} />
        <p className="earn-muted">{t("driverPay.payouts.notAllowed")}</p>
      </div>
    );
  }

  return (
    <div className="app-stack earn-screen">
      <PageHeader
        title={t("driverPay.payouts.title")}
        meta={<span className="earn-muted">{t("driverPay.payouts.subtitle")}</span>}
        breadcrumbs={[t("earnings.nav.group")]}
        actions={
          page.can_assign ? (
            <Link className="earn-rule__open hd-focusable" href="/earnings/payment-profiles">
              {t("driverPay.payouts.assignLink")}
            </Link>
          ) : undefined
        }
      />

      <div className="earn-filters">
        <Field label={t("driverPay.common.status")}>
          <Select
            value={filters.status ?? ""}
            onChange={(e) =>
              void reload({ ...now(), status: (e.target.value || null) as PayoutStatus | null })
            }
            options={[
              { value: "", label: t("driverPay.common.all") },
              ...PAYOUT_STATUSES.map((s) => ({ value: s, label: t(`driverPay.status.${s}`) })),
            ]}
          />
        </Field>
        {page.branches.length > 1 ? (
          <Field label={t("driverPay.common.branch")}>
            <Select
              value={filters.branchId ?? ""}
              onChange={(e) => void reload({ ...now(), branchId: e.target.value || null })}
              options={[
                { value: "", label: t("driverPay.common.all") },
                ...page.branches.map((b) => ({ value: b.id, label: b.name })),
              ]}
            />
          </Field>
        ) : null}
        <Field label={t("driverPay.common.from")}>
          <Input
            type="date"
            value={filters.from ?? ""}
            onChange={(e) => void reload({ ...now(), from: e.target.value || null })}
          />
        </Field>
        <Field label={t("driverPay.common.to")}>
          <Input
            type="date"
            value={filters.to ?? ""}
            onChange={(e) => void reload({ ...now(), to: e.target.value || null })}
          />
        </Field>
      </div>

      <p className="earn-muted">{t("driverPay.payouts.totalsNote")}</p>
      <dl className="earn-totals">
        {totals.map((x) => (
          <div key={x.status} className="earn-total">
            <dt>{t(`driverPay.status.${x.status}`)}</dt>
            <dd>{formats.money(x.amount, currency)}</dd>
          </div>
        ))}
      </dl>
      <DriverPayErrors errors={edit ? [] : errors} />
      {done !== null ? (
        <p className="earn-ok" role="status">
          {t("driverPay.payouts.done", { count: done })}
        </p>
      ) : null}
      {lines.length >= 500 ? (
        <p className="earn-muted">{t("driverPay.payouts.truncated")}</p>
      ) : null}

      {lines.length ? (
        <>
          {selectable.length ? (
            <div className="earn-head-row">
              <SelectAllToggle
                checked={allOn}
                onChange={(on) => setSelected(new Set(on ? selectable.map((l) => l.id) : []))}
              />
              <span className="earn-muted">
                {t("driverPay.payouts.selected", { count: selected.size })}
              </span>
            </div>
          ) : null}
          <ul className="earn-list">
            {lines.map((l) => {
              const canOverride =
                l.can_override && l.line_kind === "payout" && l.status === "calculated";
              const canCorrect =
                l.can_settle && l.line_kind === "payout" && l.status !== "calculated";
              return (
                <PayoutRow
                  key={l.id}
                  line={l}
                  currency={currency}
                  lead={
                    l.can_settle && l.status !== "settled" ? (
                      <RowToggle
                        checked={selected.has(l.id)}
                        rowLabel={`${l.driver_name ?? ""} ${l.job_numbers.join(" ")}`}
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
                  actions={
                    canOverride || canCorrect ? (
                      <>
                        {canOverride ? (
                          <Button
                            variant="ghost"
                            size="sm"
                            onClick={() => openEdit({ kind: "override", line: l })}
                          >
                            {t("driverPay.payouts.override")}
                          </Button>
                        ) : null}
                        {canCorrect ? (
                          <Button
                            variant="ghost"
                            size="sm"
                            onClick={() => openEdit({ kind: "correct", line: l })}
                          >
                            {t("driverPay.payouts.correct")}
                          </Button>
                        ) : null}
                      </>
                    ) : undefined
                  }
                />
              );
            })}
          </ul>
        </>
      ) : (
        <p className="earn-muted">{t("driverPay.payouts.empty")}</p>
      )}

      {selected.size ? (
        <div className="earn-bulk">
          <span className="earn-strong">
            {t("driverPay.payouts.selected", { count: selected.size })}
          </span>
          <div className="earn-actions">
            <ActionButton
              busyLabel={t("core.feel.working")}
              variant="primary"
              disabled={busy || !approvable.length}
              onAction={async () => {
                const r = await run(() =>
                  keyedAnswer(
                    actions.approve,
                    "PayoutsScreen.approve",
                  )(approvable.map((l) => l.id)),
                );
                if (r) await finish(r.count);
              }}
              doneLabel={false}
            >
              {t("driverPay.payouts.approve", { count: approvable.length })}
            </ActionButton>
            <Button
              variant="secondary"
              disabled={busy || !settleable.length}
              onClick={() => openEdit({ kind: "settle" })}
            >
              {t("driverPay.payouts.settle", { count: settleable.length })}
            </Button>
          </div>
        </div>
      ) : null}

      <Dialog
        open={edit?.kind === "settle"}
        title={t("driverPay.payouts.settleTitle")}
        description={t("driverPay.payouts.settleHint")}
        onClose={() => setEdit(null)}
        footer={
          <div className="earn-actions">
            <Button variant="ghost" onClick={() => setEdit(null)}>
              {t("driverPay.common.cancel")}
            </Button>
            <ActionButton
              busyLabel={t("core.feel.working")}
              variant="primary"
              disabled={busy || !settleable.length}
              onAction={async () => {
                const r = await run(() =>
                  keyedAnswer(actions.settle, "PayoutsScreen.settle")(settleable.map((l) => l.id)),
                );
                if (r) await finish(r.count);
              }}
              doneLabel={false}
            >
              {t("driverPay.payouts.settleConfirm")}
            </ActionButton>
          </div>
        }
      >
        <ul className="earn-list">
          {totalsByDriver(settleable).map((x) => (
            <li key={x.name} className="earn-item__main">
              <span>{x.name}</span>
              <span className="earn-amount">{formats.money(x.amount, currency)}</span>
            </li>
          ))}
        </ul>
        <DriverPayErrors errors={errors} />
      </Dialog>

      <Dialog
        open={edit?.kind === "override"}
        title={t("driverPay.payouts.overrideTitle")}
        description={
          edit?.kind === "override"
            ? t("driverPay.payouts.overrideHint", {
                amount: formats.money(edit.line.calculated_amount, currency),
              })
            : undefined
        }
        onClose={() => setEdit(null)}
        footer={
          <div className="earn-actions">
            <Button variant="ghost" onClick={() => setEdit(null)}>
              {t("driverPay.common.cancel")}
            </Button>
            <ActionButton
              variant="primary"
              disabled={busy || !amount.trim() || !reason.trim()}
              onAction={async () => {
                if (edit?.kind !== "override") return;
                const r = await run(() =>
                  keyedAnswer(
                    actions.override,
                    "PayoutsScreen.override",
                  )({ payoutId: edit.line.id, amount, reason }),
                );
                if (r) await finish(1);
              }}
              doneLabel={false}
            >
              {t("driverPay.common.save")}
            </ActionButton>
          </div>
        }
      >
        <Field label={t("driverPay.payouts.newAmount")} required>
          <Input
            inputMode="decimal"
            value={amount}
            maxLength={12}
            onChange={(e) => setAmount(e.target.value)}
          />
        </Field>
        <Field label={t("driverPay.common.reason")} required>
          <Input value={reason} maxLength={300} onChange={(e) => setReason(e.target.value)} />
        </Field>
        <DriverPayErrors errors={errors} />
      </Dialog>

      {edit?.kind === "correct" ? (
        <CorrectDialog
          line={edit.line}
          action={actions.correct}
          onClose={() => setEdit(null)}
          reRead={() => void reload(now())}
          onDone={() => finish(1)}
        />
      ) : null}
    </div>
  );
}

/** A line of its own beside the paid one: plus or minus an amount, with the reason. */
function CorrectDialog({
  line,
  action,
  onClose,
  reRead,
  onDone,
}: {
  line: PayoutLine;
  action: PayoutsActions["correct"];
  onClose: () => void;
  /** Closed without an answer: the lines behind are read again. */
  reRead: () => void;
  onDone: () => Promise<void>;
}) {
  const [key] = useState(() => crypto.randomUUID());
  const [direction, setDirection] = useState<"plus" | "minus">("plus");
  const [amount, setAmount] = useState("");
  const [reason, setReason] = useState("");
  const { busy, errors, run, held } = useAction(false, reRead);
  return (
    <Dialog
      open
      title={t("driverPay.payouts.correctTitle")}
      description={t("driverPay.payouts.correctHint")}
      onClose={onClose}
      footer={
        <div className="earn-actions">
          <Button variant="ghost" onClick={onClose}>
            {t("driverPay.common.cancel")}
          </Button>
          <ActionButton
            variant="primary"
            disabled={busy || !amount.trim() || !reason.trim()}
            onAction={async () => {
              const r = await run(() =>
                action({ payoutId: line.id, direction, amount, reason, requestKey: key }),
              );
              if (r) await onDone();
            }}
            doneLabel={false}
          >
            {t("driverPay.common.save")}
          </ActionButton>
        </div>
      }
    >
      <HeldFields held={held}>
        <Segmented<"plus" | "minus">
          label={t("driverPay.payouts.direction")}
          value={direction}
          onChange={setDirection}
          options={[
            { value: "plus", label: t("driverPay.payouts.plus") },
            { value: "minus", label: t("driverPay.payouts.minus") },
          ]}
        />
        <Field label={t("driverPay.common.amount")} required>
          <Input
            inputMode="decimal"
            value={amount}
            maxLength={12}
            onChange={(e) => setAmount(e.target.value)}
          />
        </Field>
        <Field label={t("driverPay.common.reason")} required>
          <Input value={reason} maxLength={300} onChange={(e) => setReason(e.target.value)} />
        </Field>
      </HeldFields>
      <DriverPayErrors errors={errors} />
    </Dialog>
  );
}
