"use client";

import { useMemo, useState } from "react";
import { ActionButton, Badge, Button, Dialog, Icon, Input, Select, Toggle } from "@/core/ui";
import { t } from "@/core/i18n";
import { HeldFields } from "@/core/ui/held-fields";
import { Field } from "@/modules/customers/components/Field";
import {
  liveBills,
  parseAmount,
  payLaterCheck,
  type DriverLimitInfo,
  type JobPanel,
  type MoneyResult,
  type PanelInvoiceRow,
  type PanelPayment,
  type JobPayment,
} from "../model";
import { MoneyErrors, MoneyLine, MoneySection, newKey, useAction } from "./shared";
import { PaymentChoice } from "./CollectDialog";
import { useFormats } from "@/core/regional/RegionalProvider";

type Done = MoneyResult<unknown>;

export interface PaymentPanelActions {
  addInvoiceRow: (input: {
    jobId: string;
    invoiceNumber: string;
    amount: string;
    reason: string | null;
    requestKey: string;
  }) => Promise<Done>;
  correctInvoiceRow: (input: {
    rowId: string;
    direction: "plus" | "minus";
    amount: string;
    reason: string;
    requestKey: string;
  }) => Promise<Done>;
  setInvoiceNumber: (input: {
    rowId: string;
    invoiceNumber: string;
    reason: string | null;
  }) => Promise<Done>;
  markNoInvoice: (input: {
    jobId: string;
    reason: string | null;
    requestKey: string;
  }) => Promise<Done>;
  setDeliveryFee: (input: {
    jobId: string;
    isCustomerPaying: boolean;
    amount: string | null;
    reason: string | null;
    requestKey: string;
  }) => Promise<Done>;
  recordPayment: (input: {
    jobId: string;
    kind: "advance" | "final" | "refund";
    modeId: string;
    amount: string;
    reference: string | null;
    reason: string | null;
    collectedByStaffId: string | null;
    collectedByDriverId: string | null;
    /** A Pay Later final above the customer's limit: the manager's reason (Phase 2 section 7.2). */
    payLaterOverrideReason?: string | null;
    requestKey: string;
  }) => Promise<Done>;
  overrideDriverLimit: (input: {
    jobId: string;
    driverId: string;
    reason: string;
  }) => Promise<Done>;
  /** Advance payment or Pay on delivery for this order (DL-852). */
  setPaymentChoice?: (input: { jobId: string; isAdvance: boolean }) => Promise<Done>;
  correctPayment: (input: {
    paymentId: string;
    direction: "plus" | "minus";
    modeId: string | null;
    amount: string;
    reason: string;
    requestKey: string;
  }) => Promise<Done>;
}

type Open =
  | null
  | { kind: "invoice" }
  | { kind: "noInvoice" }
  | { kind: "number"; row: PanelInvoiceRow }
  | { kind: "correctRow"; row: PanelInvoiceRow }
  | { kind: "fee" }
  | { kind: "pay"; pay: "advance" | "final" | "refund" }
  | { kind: "correctPay"; payment: PanelPayment }
  | { kind: "driverLimit" };

/**
 * The payment panel of a job sheet (Phase 1 section 9.1 to 9.3): the bill (all jobs of a trip on
 * one bill), its invoice rows, the delivery fee, every payment line, and what the person may do.
 * Nothing is ever edited or deleted: a mistake is fixed with a correction line and a reason.
 */
export function PaymentPanel({
  panel,
  currency,
  actions,
  payment = null,
  choiceNotSaved = false,
  advanceNotSaved = false,
  freeDelivery = false,
}: {
  panel: JobPanel;
  currency: string;
  actions: PaymentPanelActions;
  /**
   * How this order is paid (DL-850 to DL-858). When given, the final payment is no longer offered
   * here: it is taken at the last step, in the "Collect payment and complete" window.
   */
  payment?: JobPayment | null;
  /** First entry could not save the payment choice on its orders (review S1). */
  choiceNotSaved?: boolean;
  /** First entry could not record the advance typed there (DL-5707). */
  advanceNotSaved?: boolean;
  /** Free delivery covers this bill (Phase 3 section 8.1): the delivery fee is off and locked. */
  freeDelivery?: boolean;
}) {
  const formats = useFormats();
  const [open, setOpen] = useState<Open>(null);
  const choice = useAction();
  const [choiceFixed, setChoiceFixed] = useState(false);
  const money = (n: number) => formats.money(n, currency);
  const { totals, can } = panel;
  const ended = panel.job_status === "cancelled" || panel.job_status === "completed";
  const live = panel.jobs.some((j) => !j.is_cancelled);
  const jobNumber = (id: string) => panel.jobs.find((j) => j.id === id)?.job_number ?? "";
  const hasInvoice = panel.invoice_rows.some((r) => r.kind !== "no_invoice");
  const noInvoice = panel.invoice_rows.some(
    (r) => r.kind === "no_invoice" && r.job_id === panel.job_id,
  );
  const overpaid = Math.max(0, Number(totals.paid) - Number(totals.grand_total));
  const moneyBack = Math.min(overpaid, Number(panel.money_back));
  const notMoney = Number(panel.other_back);
  // Paid above the bill only because Pay Later was written off: nobody gets anything back (DL-5708).
  const nothingBack = overpaid > 0 && moneyBack <= 0 && notMoney <= 0;
  // The urgent surcharge (Phase 3 section 8.2) is the part of the grand total above the invoice
  // rows and the delivery fee: the database adds it, the screen only names it.
  const surcharge =
    Math.round(
      (Number(totals.grand_total) - Number(totals.invoice) - Number(totals.delivery_fee)) * 100,
    ) / 100;
  const corrected = new Set(panel.invoice_rows.map((r) => r.corrects_row_id).filter(Boolean));

  const close = () => setOpen(null);

  return (
    <section className="money-panel" aria-labelledby="money-panel-title">
      <div className="money-section__head">
        <h2 id="money-panel-title" className="money-section__title">
          {panel.is_trip ? t("money.panel.tripTitle") : t("money.panel.title")}
        </h2>
        {panel.is_trip ? (
          <span className="money-muted">
            {panel.jobs.map((j) => `${j.job_number} · ${j.workspace_name}`).join(", ")}
          </span>
        ) : null}
      </div>

      {advanceNotSaved && !panel.payments.some((p) => p.kind === "advance") ? (
        <p className="money-errors" role="alert">
          {t("money.timing.advanceNotSaved")}
        </p>
      ) : null}

      <div className="money-totals">
        <MoneyLine label={t("money.panel.invoiceTotal")} value={money(totals.invoice)} />
        <MoneyLine label={t("money.panel.deliveryFee")} value={money(totals.delivery_fee)} />
        {surcharge > 0 ? (
          <MoneyLine label={t("money.panel.urgentSurcharge")} value={money(surcharge)} />
        ) : null}
        <MoneyLine label={t("money.panel.grandTotal")} value={money(totals.grand_total)} strong />
        <MoneyLine label={t("money.panel.paid")} value={money(totals.paid)} />
        <MoneyLine
          label={t(
            totals.balance_due >= 0
              ? "money.panel.balanceDue"
              : nothingBack
                ? "money.panel.writtenOff"
                : "money.panel.owedBack",
          )}
          value={money(
            overpaid > 0 && !nothingBack ? moneyBack + notMoney : Math.abs(totals.balance_due),
          )}
          strong
          tone={totals.balance_due !== 0 && !nothingBack ? "danger" : "brand"}
        />
      </div>

      {panel.short && Number(totals.balance_due) > 0 && panel.job_status === "completed" ? (
        <p className="money-note money-note--bad" role="status">
          {t("money.panel.paidLessNote", {
            amount: money(totals.balance_due),
            reason: panel.short.reason,
            by: panel.short.by ?? "",
            at: formats.dateTime(panel.short.at),
          })}
        </p>
      ) : null}
      {can.late_payment ? (
        <div className="money-actions">
          <Button variant="primary" onClick={() => setOpen({ kind: "pay", pay: "final" })}>
            {t("money.panel.takeLate")}
          </Button>
        </div>
      ) : null}

      {payment && !ended && live ? (
        <div className="money-timing">
          <div className="money-timing__head">
            <span className="money-timing__label">{t("money.timing.label")}</span>
            <Badge tone={payment.is_advance ? "warn" : "neutral"}>
              {payment.is_advance
                ? t("money.timing.badgeAdvance")
                : t("money.timing.badgeOnDelivery")}
            </Badge>
          </div>
          {payment.can_choose && actions.setPaymentChoice ? (
            <PaymentChoice
              value={payment.is_advance}
              disabled={choice.busy}
              onChange={(isAdvance) =>
                void choice
                  .run(() => actions.setPaymentChoice!({ jobId: panel.job_id, isAdvance }))
                  .then((r) => {
                    if (r !== null) setChoiceFixed(true);
                  })
              }
            />
          ) : null}
          <p className="money-muted">
            {payment.is_advance ? t("money.timing.advanceHint") : t("money.timing.onDeliveryHint")}
          </p>
          {payment.collect_stage ? (
            <p className="money-muted">
              {t("money.timing.collectAt", { stage: payment.collect_stage.name })}
            </p>
          ) : null}
          {payment.field_payment_allowed === false ? (
            <p className="money-muted">{t("money.timing.deskOnly")}</p>
          ) : null}
          {choiceNotSaved && !choiceFixed ? (
            <p className="money-errors" role="alert">
              {t("money.timing.notSaved")}
            </p>
          ) : null}
          <MoneyErrors errors={choice.errors} />
        </div>
      ) : null}

      {/* A cancelled order still gives money back: its advance is owed to the customer (DL-5414). */}
      {can.record && (live || (can.refund && moneyBack > 0)) ? (
        <div className="money-actions">
          {live && !payment && !ended && totals.balance_due > 0 && can.final ? (
            <Button
              variant="primary"
              size="lg"
              onClick={() => setOpen({ kind: "pay", pay: "final" })}
            >
              {t("money.panel.takeFinal")}
            </Button>
          ) : null}
          {live && !ended && can.advance ? (
            <Button
              variant={payment?.is_advance && Number(totals.paid) <= 0 ? "primary" : "secondary"}
              size={payment?.is_advance && Number(totals.paid) <= 0 ? "lg" : undefined}
              onClick={() => setOpen({ kind: "pay", pay: "advance" })}
            >
              {t("money.panel.takeAdvance")}
            </Button>
          ) : null}
          {can.refund && moneyBack > 0 ? (
            <Button variant="secondary" onClick={() => setOpen({ kind: "pay", pay: "refund" })}>
              {t("money.panel.refund")}
            </Button>
          ) : null}
        </div>
      ) : null}
      {can.record && !can.refund && moneyBack > 0 && (ended || liveBills(panel).length > 0) ? (
        <p className="money-muted">
          {t("money.panel.refundByOffice", { amount: money(moneyBack) })}
        </p>
      ) : null}
      {notMoney > 0 ? (
        <p className="money-muted">
          {t(can.correct ? "money.panel.notMoney" : "money.panel.notMoneyAsk", {
            amount: money(notMoney),
          })}
        </p>
      ) : null}
      {can.record && (!can.final || !can.advance) && !ended ? (
        <p className="money-muted">{t("money.panel.finalAssignedOnly")}</p>
      ) : null}

      <MoneySection
        title={t("money.panel.invoiceRows")}
        actions={
          can.bill && (!ended || can.correct) && live ? (
            <>
              <Button
                size="sm"
                variant="secondary"
                icon={<Icon name="plus" size={16} />}
                onClick={() => setOpen({ kind: "invoice" })}
              >
                {t("money.panel.addRow")}
              </Button>
              {!hasInvoice && !noInvoice && !ended ? (
                <Button size="sm" variant="ghost" onClick={() => setOpen({ kind: "noInvoice" })}>
                  {t("money.panel.noInvoice")}
                </Button>
              ) : null}
            </>
          ) : null
        }
      >
        {panel.invoice_rows.length ? (
          <ul className="money-list">
            {panel.invoice_rows.map((r) => (
              <li key={r.id} className="money-item">
                <div className="money-item__main">
                  <span className="money-strong">
                    {r.kind === "no_invoice"
                      ? t("money.panel.noInvoiceRow")
                      : r.kind === "correction"
                        ? t("money.panel.correctionRow")
                        : r.invoice_number}
                  </span>
                  {panel.is_trip ? (
                    <span className="money-mono money-muted">{jobNumber(r.job_id)}</span>
                  ) : null}
                  <span className="money-amount">
                    {r.kind === "no_invoice" ? "" : money(r.amount)}
                  </span>
                </div>
                <p className="money-muted">
                  {[r.created_by_name, formats.dateTime(r.created_at), r.reason]
                    .filter(Boolean)
                    .join(" · ")}
                </p>
                {r.kind === "invoice" ? (
                  <div className="money-actions">
                    {can.edit_number && (!can.correct_own || can.correct || r.is_mine) ? (
                      <Button
                        size="sm"
                        variant="ghost"
                        onClick={() => setOpen({ kind: "number", row: r })}
                      >
                        {t("money.panel.fixNumber")}
                      </Button>
                    ) : null}
                    {can.correct || (can.correct_own && r.is_mine) ? (
                      <Button
                        size="sm"
                        variant="ghost"
                        onClick={() => setOpen({ kind: "correctRow", row: r })}
                      >
                        {t("money.panel.correctAmount")}
                      </Button>
                    ) : null}
                    {corrected.has(r.id) ? (
                      <Badge tone="info" glyph={<Icon name="receipt" size={12} />}>
                        {t("money.panel.hasCorrection")}
                      </Badge>
                    ) : null}
                  </div>
                ) : null}
              </li>
            ))}
          </ul>
        ) : (
          <p className="money-muted">{t("money.panel.noRows")}</p>
        )}
        {can.record && !can.bill && !ended ? (
          <p className="money-muted">{t("money.panel.officeBills")}</p>
        ) : null}
      </MoneySection>

      <MoneySection
        title={t("money.panel.deliveryFee")}
        actions={
          can.fee && live && (!ended || can.correct) ? (
            <Button size="sm" variant="secondary" onClick={() => setOpen({ kind: "fee" })}>
              {panel.delivery_fee ? t("money.panel.changeFee") : t("money.panel.setFee")}
            </Button>
          ) : null
        }
      >
        <p className="money-muted">
          {panel.delivery_fee
            ? panel.delivery_fee.is_customer_paying
              ? t("money.panel.feeCustomerPays", { amount: money(panel.delivery_fee.amount) })
              : t("money.panel.feeFree")
            : t("money.panel.feeNone")}
        </p>
        {freeDelivery ? <p className="money-muted">{t("money.panel.feeLockedFree")}</p> : null}
      </MoneySection>

      <MoneySection title={t("money.panel.payments")}>
        {panel.payments.length ? (
          <ul className="money-list">
            {panel.payments.map((p) => (
              <li key={p.id} className="money-item">
                <div className="money-item__main">
                  <span className="money-strong">{t(`money.kind.${p.kind}`)}</span>
                  <span>{p.mode_name}</span>
                  <span
                    className={`money-amount${p.signed_amount < 0 ? " money-amount--minus" : ""}`}
                  >
                    {money(p.signed_amount)}
                  </span>
                </div>
                <p className="money-muted">
                  {[
                    p.is_desk
                      ? t("money.panel.atDesk", { name: p.collected_by_name ?? "" })
                      : p.is_driver
                        ? t("money.panel.byDriver", { name: p.collected_by_name ?? "" })
                        : t("money.panel.byField", { name: p.collected_by_name ?? "" }),
                    formats.dateTime(p.created_at),
                    p.reference,
                    p.reason,
                  ]
                    .filter(Boolean)
                    .join(" · ")}
                </p>
                {can.correct && !p.corrects_payment_id ? (
                  <div className="money-actions">
                    <Button
                      size="sm"
                      variant="ghost"
                      onClick={() => setOpen({ kind: "correctPay", payment: p })}
                    >
                      {t("money.panel.correctPayment")}
                    </Button>
                  </div>
                ) : null}
              </li>
            ))}
          </ul>
        ) : (
          <p className="money-muted">{t("money.panel.noPayments")}</p>
        )}
      </MoneySection>

      {can.override_driver_limit && panel.driver_limit ? (
        <MoneySection
          title={t("money.panel.driverLimitTitle")}
          actions={
            panel.driver_limit.drivers.length ? (
              <Button variant="secondary" onClick={() => setOpen({ kind: "driverLimit" })}>
                {t("money.panel.allowDriver")}
              </Button>
            ) : null
          }
        >
          <p className="money-muted">
            {t("money.panel.driverLimitHelp", { amount: money(panel.driver_limit.limit) })}
          </p>
          {panel.driver_limit.drivers.some((d) => d.is_over_limit) ? (
            <ul className="money-sublist">
              {panel.driver_limit.drivers
                .filter((d) => d.is_over_limit)
                .map((d) => (
                  <li key={d.id}>
                    {t("money.panel.driverHolds", { name: d.name, amount: money(d.pending) })} ·{" "}
                    {t("money.panel.overLimit")}
                  </li>
                ))}
            </ul>
          ) : null}
          {panel.driver_limit.overrides.length ? (
            <ul className="money-sublist">
              {panel.driver_limit.overrides.map((o, i) => (
                <li key={i}>
                  {t("money.panel.allowedLine", {
                    driver: o.driver_name,
                    by: o.by ?? "",
                    reason: o.reason,
                  })}
                </li>
              ))}
            </ul>
          ) : null}
        </MoneySection>
      ) : null}

      {open?.kind === "driverLimit" && panel.driver_limit ? (
        <DriverLimitDialog
          jobId={panel.job_id}
          info={panel.driver_limit}
          money={money}
          onClose={close}
          action={actions.overrideDriverLimit}
        />
      ) : null}
      {open?.kind === "invoice" ? (
        <InvoiceRowDialog
          panel={panel}
          ended={ended}
          onClose={close}
          action={actions.addInvoiceRow}
        />
      ) : null}
      {open?.kind === "noInvoice" ? (
        <NoInvoiceDialog jobId={panel.job_id} onClose={close} action={actions.markNoInvoice} />
      ) : null}
      {open?.kind === "number" ? (
        <NumberDialog
          row={open.row}
          ended={ended}
          onClose={close}
          action={actions.setInvoiceNumber}
        />
      ) : null}
      {open?.kind === "correctRow" ? (
        <CorrectRowDialog
          row={open.row}
          money={money}
          onClose={close}
          action={actions.correctInvoiceRow}
        />
      ) : null}
      {open?.kind === "fee" ? (
        <FeeDialog
          panel={panel}
          onClose={close}
          action={actions.setDeliveryFee}
          freeDelivery={freeDelivery}
        />
      ) : null}
      {open?.kind === "pay" ? (
        <PayDialog
          panel={panel}
          kind={open.pay}
          money={money}
          moneyBack={moneyBack}
          onClose={close}
          action={actions.recordPayment}
        />
      ) : null}
      {open?.kind === "correctPay" ? (
        <CorrectPaymentDialog
          payment={open.payment}
          modes={panel.modes}
          money={money}
          onClose={close}
          action={actions.correctPayment}
        />
      ) : null}
    </section>
  );
}

// ---------------------------------------------------------------- dialogs

/**
 * A branch manager lets this bill go to an external driver who holds more cash than the company
 * limit, with a reason (Phase 1 section 9.5). Exported so the dispatch screen can offer the same
 * step when it gets the "driver_cash_limit" answer.
 */
export function DriverLimitDialog({
  jobId,
  info,
  money,
  initialDriverId,
  onClose,
  action,
}: {
  jobId: string;
  info: DriverLimitInfo;
  money: (n: number) => string;
  initialDriverId?: string;
  onClose: () => void;
  action: PaymentPanelActions["overrideDriverLimit"];
}) {
  const first = info.drivers.find((d) => d.is_over_limit) ?? info.drivers[0];
  const [driverId, setDriverId] = useState(initialDriverId ?? first?.id ?? "");
  const [reason, setReason] = useState("");
  const { busy, errors, run } = useAction();
  return (
    <Dialog
      open
      title={t("money.panel.allowDriver")}
      description={t("money.panel.allowDriverHelp")}
      onClose={onClose}
      footer={
        <Footer
          busy={busy}
          onClose={onClose}
          label={t("money.panel.allowDriverSave")}
          form="money-driver-limit-form"
        />
      }
    >
      <form
        id="money-driver-limit-form"
        className="money-form"
        onSubmit={(e) => {
          e.preventDefault();
          void run(() => action({ jobId, driverId, reason })).then((r) => r !== null && onClose());
        }}
      >
        <MoneyErrors errors={errors} />
        {info.drivers.length ? (
          <Field label={t("money.panel.driver")} required>
            <Select
              value={driverId}
              onChange={(e) => setDriverId(e.target.value)}
              options={info.drivers.map((d) => ({
                value: d.id,
                label: t("money.panel.driverHolds", { name: d.name, amount: money(d.pending) }),
              }))}
            />
          </Field>
        ) : (
          <p className="money-muted">{t("money.panel.noDrivers")}</p>
        )}
        <Field label={t("money.common.reason")} required>
          <Input value={reason} maxLength={300} onChange={(e) => setReason(e.target.value)} />
        </Field>
      </form>
    </Dialog>
  );
}

function Footer({
  busy,
  onClose,
  label,
  form,
}: {
  busy: boolean;
  onClose: () => void;
  label: string;
  form: string;
}) {
  return (
    <div className="money-actions money-actions--end">
      <Button variant="ghost" onClick={onClose} disabled={busy}>
        {t("money.common.back")}
      </Button>
      <ActionButton type="submit" form={form} variant="primary" busy={busy} doneLabel={false}>
        {label}
      </ActionButton>
    </div>
  );
}

function InvoiceRowDialog({
  panel,
  ended,
  onClose,
  action,
}: {
  panel: JobPanel;
  ended: boolean;
  onClose: () => void;
  action: PaymentPanelActions["addInvoiceRow"];
}) {
  const [key] = useState(newKey);
  const [jobId, setJobId] = useState(panel.job_id);
  const [number, setNumber] = useState("");
  const [amount, setAmount] = useState("");
  const [reason, setReason] = useState("");
  const { busy, errors, run, held } = useAction();
  const liveJobs = panel.jobs.filter((j) => !j.is_cancelled);
  return (
    <Dialog
      open
      title={t("money.panel.addRow")}
      description={t("money.panel.addRowHelp")}
      onClose={onClose}
      footer={
        <Footer
          busy={busy}
          onClose={onClose}
          label={t("money.common.save")}
          form="money-row-form"
        />
      }
    >
      <form
        id="money-row-form"
        className="money-form"
        onSubmit={(e) => {
          e.preventDefault();
          if (!parseAmount(amount)) return;
          void run(() =>
            action({
              jobId,
              invoiceNumber: number,
              amount,
              reason: reason || null,
              requestKey: key,
            }),
          ).then((r) => r !== null && onClose());
        }}
      >
        <MoneyErrors errors={errors} />
        <HeldFields held={held}>
          {liveJobs.length > 1 ? (
            <Field label={t("money.panel.forJob")}>
              <Select
                value={jobId}
                onChange={(e) => setJobId(e.target.value)}
                options={liveJobs.map((j) => ({
                  value: j.id,
                  label: `${j.job_number} · ${j.workspace_name}`,
                }))}
              />
            </Field>
          ) : null}
          <Field label={t("money.panel.invoiceNumber")} required>
            <Input
              value={number}
              maxLength={60}
              onChange={(e) => setNumber(e.target.value)}
              autoComplete="off"
            />
          </Field>
          <AmountField value={amount} onChange={setAmount} />
          {ended ? (
            <Field
              label={t("money.common.reason")}
              required
              hint={t("money.panel.afterCompletedHint")}
            >
              <Input value={reason} maxLength={300} onChange={(e) => setReason(e.target.value)} />
            </Field>
          ) : null}
        </HeldFields>
      </form>
    </Dialog>
  );
}

function NoInvoiceDialog({
  jobId,
  onClose,
  action,
}: {
  jobId: string;
  onClose: () => void;
  action: PaymentPanelActions["markNoInvoice"];
}) {
  const [key] = useState(newKey);
  const [reason, setReason] = useState("");
  const { busy, errors, run, held } = useAction();
  return (
    <Dialog
      open
      title={t("money.panel.noInvoice")}
      description={t("money.panel.noInvoiceHelp")}
      onClose={onClose}
      footer={
        <Footer
          busy={busy}
          onClose={onClose}
          label={t("money.panel.noInvoiceConfirm")}
          form="money-noinv-form"
        />
      }
    >
      <form
        id="money-noinv-form"
        className="money-form"
        onSubmit={(e) => {
          e.preventDefault();
          void run(() => action({ jobId, reason: reason || null, requestKey: key })).then(
            (r) => r !== null && onClose(),
          );
        }}
      >
        <MoneyErrors errors={errors} />
        <HeldFields held={held}>
          {/* The database requires a reason (money is never marked "no invoice" silently). */}
          <Field label={t("money.common.reason")} required>
            <Input value={reason} maxLength={300} onChange={(e) => setReason(e.target.value)} />
          </Field>
        </HeldFields>
      </form>
    </Dialog>
  );
}

function NumberDialog({
  row,
  ended,
  onClose,
  action,
}: {
  row: PanelInvoiceRow;
  ended: boolean;
  onClose: () => void;
  action: PaymentPanelActions["setInvoiceNumber"];
}) {
  const [number, setNumber] = useState(row.invoice_number ?? "");
  const [reason, setReason] = useState("");
  const { busy, errors, run } = useAction();
  return (
    <Dialog
      open
      title={t("money.panel.fixNumber")}
      description={t("money.panel.fixNumberHelp")}
      onClose={onClose}
      footer={
        <Footer
          busy={busy}
          onClose={onClose}
          label={t("money.common.save")}
          form="money-number-form"
        />
      }
    >
      <form
        id="money-number-form"
        className="money-form"
        onSubmit={(e) => {
          e.preventDefault();
          void run(() =>
            action({ rowId: row.id, invoiceNumber: number, reason: reason || null }),
          ).then((r) => r !== null && onClose());
        }}
      >
        <MoneyErrors errors={errors} />
        <Field label={t("money.panel.invoiceNumber")} required>
          <Input
            value={number}
            maxLength={60}
            onChange={(e) => setNumber(e.target.value)}
            autoComplete="off"
          />
        </Field>
        {ended ? (
          <Field label={t("money.common.reason")} required>
            <Input value={reason} maxLength={300} onChange={(e) => setReason(e.target.value)} />
          </Field>
        ) : null}
      </form>
    </Dialog>
  );
}

function CorrectRowDialog({
  row,
  money,
  onClose,
  action,
}: {
  row: PanelInvoiceRow;
  money: (n: number) => string;
  onClose: () => void;
  action: PaymentPanelActions["correctInvoiceRow"];
}) {
  const [key] = useState(newKey);
  const [direction, setDirection] = useState<"plus" | "minus">("minus");
  const [amount, setAmount] = useState("");
  const [reason, setReason] = useState("");
  const { busy, errors, run, held } = useAction();
  return (
    <Dialog
      open
      title={t("money.panel.correctAmount")}
      description={t("money.panel.correctRowHelp", {
        number: row.invoice_number ?? "",
        amount: money(row.amount),
      })}
      onClose={onClose}
      footer={
        <Footer
          busy={busy}
          onClose={onClose}
          label={t("money.common.saveCorrection")}
          form="money-corr-form"
        />
      }
    >
      <form
        id="money-corr-form"
        className="money-form"
        onSubmit={(e) => {
          e.preventDefault();
          void run(() =>
            action({ rowId: row.id, direction, amount, reason, requestKey: key }),
          ).then((r) => r !== null && onClose());
        }}
      >
        <MoneyErrors errors={errors} />
        <HeldFields held={held}>
          <DirectionField value={direction} onChange={setDirection} />
          <AmountField value={amount} onChange={setAmount} />
          <Field label={t("money.common.reason")} required>
            <Input value={reason} maxLength={300} onChange={(e) => setReason(e.target.value)} />
          </Field>
        </HeldFields>
      </form>
    </Dialog>
  );
}

function FeeDialog({
  panel,
  onClose,
  action,
  freeDelivery = false,
}: {
  panel: JobPanel;
  onClose: () => void;
  action: PaymentPanelActions["setDeliveryFee"];
  freeDelivery?: boolean;
}) {
  const [key] = useState(newKey);
  const [paying, setPaying] = useState(
    freeDelivery ? false : (panel.delivery_fee?.is_customer_paying ?? true),
  );
  const [amount, setAmount] = useState(
    panel.delivery_fee?.is_customer_paying ? String(panel.delivery_fee.amount) : "",
  );
  const [reason, setReason] = useState("");
  const { busy, errors, run, held } = useAction();
  const changing = panel.delivery_fee !== null;
  return (
    <Dialog
      open
      title={changing ? t("money.panel.changeFee") : t("money.panel.setFee")}
      description={t("money.panel.feeHelp")}
      onClose={onClose}
      footer={
        <Footer
          busy={busy}
          onClose={onClose}
          label={t("money.common.save")}
          form="money-fee-form"
        />
      }
    >
      <form
        id="money-fee-form"
        className="money-form"
        onSubmit={(e) => {
          e.preventDefault();
          void run(() =>
            action({
              jobId: panel.job_id,
              isCustomerPaying: paying,
              amount: paying ? amount : null,
              reason: reason || null,
              requestKey: key,
            }),
          ).then((r) => r !== null && onClose());
        }}
      >
        <MoneyErrors errors={errors} />
        <HeldFields held={held}>
          <Toggle
            checked={paying}
            onChange={setPaying}
            label={t("money.panel.customerPays")}
            hint={freeDelivery ? t("money.panel.feeLockedFree") : undefined}
            disabled={freeDelivery}
          />
          {paying ? <AmountField value={amount} onChange={setAmount} /> : null}
          {changing ? (
            <Field label={t("money.common.reason")} required>
              <Input value={reason} maxLength={300} onChange={(e) => setReason(e.target.value)} />
            </Field>
          ) : null}
        </HeldFields>
      </form>
    </Dialog>
  );
}

function PayDialog({
  panel,
  kind,
  money,
  moneyBack,
  onClose,
  action,
}: {
  panel: JobPanel;
  kind: "advance" | "final" | "refund";
  money: (n: number) => string;
  moneyBack: number;
  onClose: () => void;
  action: PaymentPanelActions["recordPayment"];
}) {
  const [key] = useState(newKey);
  // Pay Later is only ever a final payment (Phase 2 section 7.2), never an advance or a refund.
  // Points are used only through "Use points", with the customer's code (Phase 3, DL-931).
  const modes = panel.modes.filter(
    (m) => (kind === "final" || m.base_key !== "pay_later") && m.base_key !== "loyalty_points",
  );
  const cash = modes.find((m) => m.base_key === "cash") ?? modes[0];
  const [modeId, setModeId] = useState(cash?.id ?? "");
  const isPayLater = modes.find((m) => m.id === modeId)?.base_key === "pay_later";
  const [overrideReason, setOverrideReason] = useState("");
  const [amount, setAmount] = useState(
    kind === "final"
      ? String(panel.totals.balance_due)
      : kind === "refund"
        ? String(moneyBack)
        : "",
  );
  const [reference, setReference] = useState("");
  const [reason, setReason] = useState("");
  // Who has the money: the person recording it (at the desk, or in the field when on the job),
  // someone else on the job, or the external driver.
  const collectors = useMemo(() => {
    const list: Array<{ value: string; label: string }> = [];
    const me = panel.collectors.find((c) => c.is_me);
    list.push({
      value: "me",
      label: me ? t("money.pay.me") : t("money.pay.meDesk"),
    });
    for (const c of panel.collectors)
      if (!c.is_me) list.push({ value: `s:${c.staff_id}`, label: c.name });
    if (panel.external_driver)
      list.push({
        value: `d:${panel.external_driver.id}`,
        label: t("money.pay.driver", { name: panel.external_driver.name }),
      });
    return list;
  }, [panel]);
  const [collector, setCollector] = useState("me");
  const { busy, errors, run, held } = useAction();
  const title = t(`money.pay.title.${kind}`);
  const payLater = isPayLater ? payLaterCheck(panel.pay_later, amount) : null;
  return (
    <Dialog
      open
      title={title}
      description={
        kind === "final"
          ? t("money.pay.finalHelp", { amount: money(panel.totals.balance_due) })
          : kind === "refund"
            ? t("money.pay.refundHelp", { amount: money(moneyBack) })
            : t("money.pay.advanceHelp")
      }
      onClose={onClose}
      footer={
        <Footer busy={busy} onClose={onClose} label={t("money.pay.save")} form="money-pay-form" />
      }
    >
      <form
        id="money-pay-form"
        className="money-form"
        onSubmit={(e) => {
          e.preventDefault();
          void run(() =>
            action({
              jobId: panel.job_id,
              kind,
              modeId,
              amount,
              reference: reference || null,
              reason: reason || null,
              collectedByStaffId: collector.startsWith("s:") ? collector.slice(2) : null,
              collectedByDriverId: collector.startsWith("d:") ? collector.slice(2) : null,
              payLaterOverrideReason: payLater === "override" ? overrideReason || null : null,
              requestKey: key,
            }),
          ).then((r) => r !== null && onClose());
        }}
      >
        <MoneyErrors errors={errors} />
        <HeldFields held={held}>
          <Field label={t("money.pay.mode")} required>
            <Select
              value={modeId}
              onChange={(e) => setModeId(e.target.value)}
              options={modes.map((m) => ({ value: m.id, label: m.name }))}
            />
          </Field>
          <AmountField value={amount} onChange={setAmount} />
          {kind === "final" ? <p className="money-muted">{t("money.pay.splitHint")}</p> : null}
          {isPayLater ? (
            <PayLaterInfo info={panel.pay_later} check={payLater} money={money} />
          ) : null}
          {payLater === "override" ? (
            <Field
              label={t("money.payLater.overrideReason")}
              hint={t("money.payLater.overrideHint")}
              required
            >
              <Input
                value={overrideReason}
                maxLength={300}
                onChange={(e) => setOverrideReason(e.target.value)}
              />
            </Field>
          ) : null}
          <Field label={kind === "refund" ? t("money.pay.paidBackBy") : t("money.pay.collectedBy")}>
            <Select
              value={collector}
              onChange={(e) => setCollector(e.target.value)}
              options={collectors}
            />
          </Field>
          <Field label={t("money.pay.reference")} hint={t("money.pay.referenceHint")}>
            <Input
              value={reference}
              maxLength={80}
              onChange={(e) => setReference(e.target.value)}
              autoComplete="off"
            />
          </Field>
          {kind === "refund" ? (
            <Field label={t("money.common.reason")} required>
              <Input value={reason} maxLength={300} onChange={(e) => setReason(e.target.value)} />
            </Field>
          ) : null}
        </HeldFields>
      </form>
    </Dialog>
  );
}

function CorrectPaymentDialog({
  payment,
  modes,
  money,
  onClose,
  action,
}: {
  payment: PanelPayment;
  modes: JobPanel["modes"];
  money: (n: number) => string;
  onClose: () => void;
  action: PaymentPanelActions["correctPayment"];
}) {
  const [key] = useState(newKey);
  // A correction up never goes into Pay Later: more on Pay Later is a new final payment.
  const plusModes = modes.filter(
    (m) => m.base_key !== "pay_later" && m.base_key !== "loyalty_points",
  );
  const [direction, setDirection] = useState<"plus" | "minus">("minus");
  const [modeId, setModeId] = useState(
    plusModes.some((m) => m.id === payment.mode_id) ? payment.mode_id : (plusModes[0]?.id ?? ""),
  );
  const [amount, setAmount] = useState("");
  const [reason, setReason] = useState("");
  const { busy, errors, run, held } = useAction();
  return (
    <Dialog
      open
      title={t("money.panel.correctPayment")}
      description={t("money.pay.correctHelp", {
        mode: payment.mode_name,
        amount: money(payment.amount),
      })}
      onClose={onClose}
      footer={
        <Footer
          busy={busy}
          onClose={onClose}
          label={t("money.common.saveCorrection")}
          form="money-cpay-form"
        />
      }
    >
      <form
        id="money-cpay-form"
        className="money-form"
        onSubmit={(e) => {
          e.preventDefault();
          void run(() =>
            action({
              paymentId: payment.id,
              direction,
              modeId: direction === "plus" ? modeId : null,
              amount,
              reason,
              requestKey: key,
            }),
          ).then((r) => r !== null && onClose());
        }}
      >
        <MoneyErrors errors={errors} />
        <HeldFields held={held}>
          <DirectionField value={direction} onChange={setDirection} />
          {direction === "plus" ? (
            <Field label={t("money.pay.mode")}>
              <Select
                value={modeId}
                onChange={(e) => setModeId(e.target.value)}
                options={plusModes.map((m) => ({ value: m.id, label: m.name }))}
              />
            </Field>
          ) : null}
          <AmountField value={amount} onChange={setAmount} />
          <Field label={t("money.common.reason")} required>
            <Input value={reason} maxLength={300} onChange={(e) => setReason(e.target.value)} />
          </Field>
        </HeldFields>
      </form>
    </Dialog>
  );
}

/** The customer's Pay Later account as a Pay Later final is taken: owed, limit, still available. */
function PayLaterInfo({
  info,
  check,
  money,
}: {
  info: JobPanel["pay_later"];
  check: ReturnType<typeof payLaterCheck> | null;
  money: (n: number) => string;
}) {
  if (!info)
    return (
      <p className="money-note money-note--bad" role="status">
        {t("money.payLater.unavailable")}
      </p>
    );
  return (
    <div className="money-paylater" role="status">
      <dl className="money-paylater__facts">
        <div>
          <dt>{t("money.payLater.owes")}</dt>
          <dd className="money-mono money-strong">{money(info.balance)}</dd>
        </div>
        <div>
          <dt>{t("money.payLater.limit")}</dt>
          <dd className="money-mono money-strong">{money(info.limit)}</dd>
        </div>
        <div>
          <dt>{t("money.payLater.available")}</dt>
          <dd className="money-mono money-strong">{money(info.available)}</dd>
        </div>
      </dl>
      {check === "override" ? (
        <p className="money-note money-note--bad">{t("money.payLater.overManager")}</p>
      ) : check === "over_limit" ? (
        <p className="money-note money-note--bad">{t("money.payLater.overLimit")}</p>
      ) : null}
    </div>
  );
}

/** An amount box: numbers only, at most 2 decimals; the database checks it again. */
export function AmountField({
  value,
  onChange,
  label,
}: {
  value: string;
  onChange: (v: string) => void;
  label?: string;
}) {
  const bad = value.trim() !== "" && !parseAmount(value);
  return (
    <Field
      label={label ?? t("money.common.amount")}
      required
      error={bad ? t("money.errors.amount_invalid") : undefined}
    >
      <Input
        value={value}
        inputMode="decimal"
        mono
        maxLength={13}
        invalid={bad}
        onChange={(e) => onChange(e.target.value.replace(/[^0-9.,]/g, ""))}
        autoComplete="off"
      />
    </Field>
  );
}

/** Up or down, as two big buttons (never a checkbox). */
function DirectionField({
  value,
  onChange,
}: {
  value: "plus" | "minus";
  onChange: (v: "plus" | "minus") => void;
}) {
  return (
    <div className="money-choice" role="radiogroup" aria-label={t("money.common.direction")}>
      {(["minus", "plus"] as const).map((d) => (
        <button
          key={d}
          type="button"
          role="radio"
          aria-checked={value === d}
          className={`money-choice__option${value === d ? " is-on" : ""}`}
          onClick={() => onChange(d)}
        >
          {t(`money.common.${d}`)}
        </button>
      ))}
    </div>
  );
}
