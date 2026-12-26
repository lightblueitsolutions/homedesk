"use client";

import { useMemo, useState } from "react";
import { ActionButton, Button, Dialog, Icon, Input, Select } from "@/core/ui";
import { Field } from "@/modules/customers/components/Field";
import { t } from "@/core/i18n";
import {
  collectCheck,
  parseAmount,
  payLaterCheck,
  type CollectLine,
  type JobPanel,
  type JobPayment,
  type MoneyResult,
} from "../model";
import { MoneyErrors, newKey, useAction } from "./shared";
import { AmountField } from "./PaymentPanel";
import { useFormats } from "@/core/regional/RegionalProvider";

export interface CompleteAndCollectInput {
  jobId: string;
  invoiceNumber: string | null;
  invoiceAmount: string | null;
  payments: Array<{
    modeId: string;
    amount: string;
    reference: string | null;
    payLaterOverrideReason: string | null;
  }>;
  proofNote: string | null;
  /** Who has the money: null means the person saving (review B2). */
  collectedByStaffId: string | null;
  collectedByDriverId: string | null;
  /** The balance the window showed; the database refuses the save if it changed (review B1). */
  expectedBalance: string;
  requestKey: string;
}

export type CompleteAndCollect = (input: CompleteAndCollectInput) => Promise<MoneyResult<unknown>>;

const MAX_LINES = 6;

/**
 * The last step of a job (DL-854 to DL-857): the invoice if it is still missing, the balance in one
 * or more of the company's payment modes, and Completed, in one save. Nothing is asked before this
 * step. Phone-first: one column, big buttons, the total and what is left always in view.
 */
export function CollectDialog({
  open,
  onClose,
  onDone,
  panel,
  payment,
  currency,
  action,
  withNote = false,
}: {
  open: boolean;
  onClose: () => void;
  onDone?: () => void;
  panel: JobPanel;
  payment: JobPayment;
  currency: string;
  action: CompleteAndCollect;
  /** The person on the job leaves a delivery note here (the phone). */
  withNote?: boolean;
}) {
  const formats = useFormats();
  const money = (n: number | string) => formats.money(n, currency);
  // Points are used only through "Use points", with the customer's code (Phase 3, DL-931).
  const modes = panel.modes.filter((m) => m.base_key !== "loyalty_points");
  const firstMode = modes.find((m) => m.is_cash_like)?.id ?? modes[0]?.id ?? "";
  const balance = Number(payment.balance_due);
  const [invoiceNumber, setInvoiceNumber] = useState("");
  const [invoiceAmount, setInvoiceAmount] = useState("");
  const [lines, setLines] = useState<CollectLine[]>(() =>
    balance > 0
      ? [{ key: newKey(), modeId: firstMode, amount: String(balance), reference: "" }]
      : [],
  );
  const [override, setOverride] = useState("");
  const [note, setNote] = useState("");
  const [requestKey] = useState(newKey);
  const { busy, errors, run } = useAction();

  // Who has the money (review B2), as on the final-payment form: the person saving, someone else
  // on the job, or the external driver. It starts on whoever did the job, so a driver's cash goes
  // to the driver's cash in hand and handover, not to the desk's day.
  const collectors = useMemo(() => {
    const list: Array<{ value: string; label: string }> = [];
    const me = panel.collectors.find((c) => c.is_me);
    list.push({ value: "me", label: me ? t("money.pay.me") : t("money.pay.meDesk") });
    for (const c of panel.collectors)
      if (!c.is_me) list.push({ value: `s:${c.staff_id}`, label: c.name });
    if (panel.external_driver)
      list.push({
        value: `d:${panel.external_driver.id}`,
        label: t("money.pay.driver", { name: panel.external_driver.name }),
      });
    return list;
  }, [panel]);
  const [collector, setCollector] = useState(() => {
    if (panel.collectors.some((c) => c.is_me && c.on_job)) return "me";
    const onJob = panel.collectors.find((c) => !c.is_me && c.on_job);
    if (onJob) return `s:${onJob.staff_id}`;
    if (panel.external_driver) return `d:${panel.external_driver.id}`;
    return "me";
  });

  const askInvoice = payment.needs_invoice;
  const check = collectCheck(balance, askInvoice ? invoiceAmount : null, lines);
  // A newly typed invoice changes what is due: keep a single line in step with it.
  const syncSingle = (amount: string) => {
    setInvoiceAmount(amount);
    const due = collectCheck(balance, amount, []).due;
    if (lines.length <= 1 && due > 0) {
      setLines([
        {
          key: lines[0]?.key ?? newKey(),
          modeId: lines[0]?.modeId ?? firstMode,
          amount: String(due),
          reference: lines[0]?.reference ?? "",
        },
      ]);
    }
  };
  const update = (key: string, change: Partial<CollectLine>) =>
    setLines((ls) => ls.map((l) => (l.key === key ? { ...l, ...change } : l)));
  // One line per mode (review N3): a mode used on one line is not offered on another.
  const usedModes = new Set(lines.map((l) => l.modeId));
  const freeMode = modes.find((m) => !usedModes.has(m.id))?.id ?? null;
  const addLine = () => {
    if (!freeMode) return;
    const nextMode = freeMode;
    setLines((ls) => [
      ...ls,
      {
        key: newKey(),
        modeId: nextMode,
        amount: check.left > 0 ? String(check.left) : "",
        reference: "",
      },
    ]);
  };
  const removeLine = (key: string) => setLines((ls) => ls.filter((l) => l.key !== key));

  const payLaterMode = modes.find((m) => m.base_key === "pay_later")?.id ?? null;
  const payLaterLine = lines.find((l) => l.modeId === payLaterMode);
  const payLaterState = payLaterLine ? payLaterCheck(panel.pay_later, payLaterLine.amount) : "ok";
  const invoiceOk =
    !askInvoice || (invoiceNumber.trim() !== "" && Boolean(parseAmount(invoiceAmount)));
  const canSave =
    invoiceOk &&
    check.ok &&
    payLaterState !== "over_limit" &&
    payLaterState !== "off" &&
    (payLaterState !== "override" || override.trim() !== "");

  const save = async () => {
    const done = await run(() =>
      action({
        jobId: panel.job_id,
        invoiceNumber: askInvoice ? invoiceNumber.trim() : null,
        invoiceAmount: askInvoice ? invoiceAmount.trim() : null,
        payments: lines.map((l) => ({
          modeId: l.modeId,
          amount: l.amount.trim(),
          reference: l.reference.trim() || null,
          payLaterOverrideReason:
            l.modeId === payLaterMode && override.trim() ? override.trim() : null,
        })),
        proofNote: withNote ? note.trim() || null : null,
        collectedByStaffId: lines.length && collector.startsWith("s:") ? collector.slice(2) : null,
        collectedByDriverId: lines.length && collector.startsWith("d:") ? collector.slice(2) : null,
        expectedBalance: String(payment.balance_due),
        requestKey,
      }),
    );
    if (done !== null) {
      onDone?.();
      onClose();
    }
  };

  const title = check.due > 0 ? t("money.collect.title") : t("money.collect.titleNoMoney");

  return (
    <Dialog
      open={open}
      title={title}
      onClose={onClose}
      footer={
        <div className="money-collect__footer">
          <Button variant="secondary" onClick={onClose} disabled={busy}>
            {t("money.common.cancel")}
          </Button>
          <ActionButton
            busy={busy}
            doneLabel={false}
            variant="primary"
            size="lg"
            onAction={() => save()}
            disabled={!canSave}
          >
            {check.due > 0
              ? t("money.collect.saveWithMoney", { amount: money(check.due) })
              : t("money.collect.save")}
          </ActionButton>
        </div>
      }
    >
      <div className="money-collect">
        <div className="money-collect__due" aria-live="polite">
          <span className="money-collect__due-label">{t("money.collect.toCollect")}</span>
          <span className="money-collect__due-value">{money(check.due)}</span>
          {Number(payment.paid) > 0 ? (
            <span className="money-muted">
              {t("money.collect.alreadyPaid", { amount: money(payment.paid) })}
            </span>
          ) : null}
        </div>

        {askInvoice ? (
          <fieldset className="money-collect__group">
            <legend className="money-collect__legend">{t("money.collect.invoiceTitle")}</legend>
            <p className="money-muted">{t("money.collect.invoiceHint")}</p>
            <Field label={t("money.panel.invoiceNumber")} required>
              <Input
                value={invoiceNumber}
                maxLength={60}
                autoComplete="off"
                onChange={(e) => setInvoiceNumber(e.target.value)}
              />
            </Field>
            <AmountField
              label={t("money.collect.invoiceAmount")}
              value={invoiceAmount}
              onChange={syncSingle}
            />
          </fieldset>
        ) : null}

        {check.due > 0 || lines.length ? (
          <fieldset className="money-collect__group">
            <legend className="money-collect__legend">{t("money.collect.paymentsTitle")}</legend>
            {lines.map((l, i) => {
              const mode = modes.find((m) => m.id === l.modeId);
              return (
                <div key={l.key} className="money-collect__line">
                  <div className="money-collect__line-head">
                    <span className="money-collect__line-title">
                      {t("money.collect.line", { n: i + 1 })}
                    </span>
                    {lines.length > 1 ? (
                      <Button
                        variant="ghost"
                        size="sm"
                        icon={<Icon name="x" size={16} />}
                        onClick={() => removeLine(l.key)}
                      >
                        {t("money.collect.removeLine")}
                      </Button>
                    ) : null}
                  </div>
                  <div
                    className="money-collect__modes"
                    role="radiogroup"
                    aria-label={t("money.collect.modeOf", { n: i + 1 })}
                  >
                    {modes.map((m) => (
                      <button
                        key={m.id}
                        type="button"
                        role="radio"
                        aria-checked={l.modeId === m.id}
                        disabled={l.modeId !== m.id && usedModes.has(m.id)}
                        className={`money-choice__option${l.modeId === m.id ? " is-on" : ""}`}
                        onClick={() => update(l.key, { modeId: m.id })}
                      >
                        {m.name}
                      </button>
                    ))}
                  </div>
                  <AmountField value={l.amount} onChange={(v) => update(l.key, { amount: v })} />
                  {mode && !mode.is_cash_like && mode.base_key !== "pay_later" ? (
                    <Field
                      label={t("money.collect.reference")}
                      hint={t("money.collect.referenceHint")}
                    >
                      <Input
                        value={l.reference}
                        maxLength={80}
                        autoComplete="off"
                        onChange={(e) => update(l.key, { reference: e.target.value })}
                      />
                    </Field>
                  ) : null}
                </div>
              );
            })}
            {lines.length < MAX_LINES && freeMode ? (
              <Button variant="secondary" icon={<Icon name="plus" size={16} />} onClick={addLine}>
                {t("money.collect.addLine")}
              </Button>
            ) : null}
            <div
              className={`money-collect__left${check.left === 0 ? " is-done" : ""}`}
              aria-live="polite"
            >
              {check.left === 0
                ? t("money.collect.allCovered")
                : check.left > 0
                  ? t("money.collect.left", { amount: money(check.left) })
                  : t("money.collect.tooMuch", { amount: money(-check.left) })}
            </div>
            {collectors.length > 1 ? (
              <Field
                label={t("money.collect.whoHasMoney")}
                hint={t("money.collect.whoHasMoneyHint")}
              >
                <Select
                  value={collector}
                  onChange={(e) => setCollector(e.target.value)}
                  options={collectors}
                />
              </Field>
            ) : null}
          </fieldset>
        ) : null}

        {payLaterLine && payLaterState === "override" ? (
          <Field label={t("money.payLater.overrideReason")} required>
            <Input value={override} maxLength={300} onChange={(e) => setOverride(e.target.value)} />
          </Field>
        ) : null}
        {payLaterLine && (payLaterState === "over_limit" || payLaterState === "off") ? (
          <p className="money-errors" role="alert">
            {t(
              payLaterState === "off"
                ? "money.errors.pay_later_off"
                : "money.errors.pay_later_over_limit",
            )}
          </p>
        ) : null}

        {withNote ? (
          <Field label={t("money.collect.note")} hint={t("money.collect.noteHint")}>
            <textarea
              className="money-textarea"
              rows={2}
              maxLength={1000}
              value={note}
              onChange={(e) => setNote(e.target.value)}
            />
          </Field>
        ) : null}

        <MoneyErrors errors={errors} />
      </div>
    </Dialog>
  );
}

/**
 * Advance payment or Pay on delivery for one order, as two big buttons (never a checkbox).
 * Pay on delivery is the company default unless the workspace says otherwise (DL-850).
 */
export function PaymentChoice({
  value,
  onChange,
  disabled,
  label,
}: {
  /** null: nothing chosen yet (several workspaces with different defaults). */
  value: boolean | null;
  onChange: (isAdvance: boolean) => void;
  disabled?: boolean;
  label?: string;
}) {
  const options = useMemo(
    () => [
      { advance: false, text: t("money.timing.onDelivery") },
      { advance: true, text: t("money.timing.advance") },
    ],
    [],
  );
  return (
    <div className="money-choice" role="radiogroup" aria-label={label ?? t("money.timing.label")}>
      {options.map((o) => (
        <button
          key={String(o.advance)}
          type="button"
          role="radio"
          aria-checked={value === o.advance}
          disabled={disabled}
          className={`money-choice__option${value === o.advance ? " is-on" : ""}`}
          onClick={() => onChange(o.advance)}
        >
          {o.text}
        </button>
      ))}
    </div>
  );
}
