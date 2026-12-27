"use client";

import { useMemo, useState } from "react";
import { Dialog, Input, Select } from "@/core/ui";
import { t } from "@/core/i18n";
import { HeldFields } from "@/core/ui/held-fields";
import { Field } from "@/modules/customers/components/Field";
import { payLaterCheck, type JobPanel, type PanelPayment } from "../model";
import type { PaymentPanelActions } from "./payment-actions";
import { AmountField, DirectionField, MoneyDialogFooter } from "./MoneyFields";
import { MoneyErrors, newKey, useAction } from "./shared";

export function PayDialog({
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
        <MoneyDialogFooter
          busy={busy}
          onClose={onClose}
          label={t("money.pay.save")}
          form="money-pay-form"
        />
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

export function CorrectPaymentDialog({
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
      description={t(
        payment.kind === "refund" ? "money.pay.correctRefundHelp" : "money.pay.correctHelp",
        { mode: payment.mode_name, amount: money(payment.amount) },
      )}
      onClose={onClose}
      footer={
        <MoneyDialogFooter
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
