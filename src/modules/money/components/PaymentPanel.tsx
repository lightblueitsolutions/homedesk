"use client";

import { useState } from "react";
import { Badge, Button, Icon } from "@/core/ui";
import { t } from "@/core/i18n";
import {
  liveBills,
  type JobPanel,
  type JobPayment,
  type PanelInvoiceRow,
  type PanelPayment,
} from "../model";
import { MoneyErrors, MoneyLine, MoneySection, useAction } from "./shared";
import { PaymentChoice } from "./MoneyFields";
import type { PaymentPanelActions } from "./payment-actions";
import { useFormats } from "@/core/regional/RegionalProvider";
import { laterWindow } from "@/core/ui/later";

const bill = () => import("./BillDialogs");
const CorrectRowDialog = laterWindow(() => bill().then((m) => m.CorrectRowDialog));
const DriverLimitDialog = laterWindow(() => bill().then((m) => m.DriverLimitDialog));
const FeeDialog = laterWindow(() => bill().then((m) => m.FeeDialog));
const InvoiceRowDialog = laterWindow(() => bill().then((m) => m.InvoiceRowDialog));
const NoInvoiceDialog = laterWindow(() => bill().then((m) => m.NoInvoiceDialog));
const NumberDialog = laterWindow(() => bill().then((m) => m.NumberDialog));
const payment = () => import("./PaymentDialogs");
const CorrectPaymentDialog = laterWindow(() => payment().then((m) => m.CorrectPaymentDialog));
const PayDialog = laterWindow(() => payment().then((m) => m.PayDialog));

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
                  <span className="money-strong">
                    {/* Less given back is money that stays: a line above zero (DL-6043). */}
                    {p.kind === "correction_plus" &&
                    panel.payments.some(
                      (o) => o.id === p.corrects_payment_id && o.kind === "refund",
                    )
                      ? t("money.kind.refund_less")
                      : t(`money.kind.${p.kind}`)}
                  </span>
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
