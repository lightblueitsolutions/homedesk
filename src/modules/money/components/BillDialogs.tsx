"use client";

import { useState } from "react";
import { Dialog, Input, Select, Toggle } from "@/core/ui";
import { t } from "@/core/i18n";
import { HeldFields } from "@/core/ui/held-fields";
import { Field } from "@/modules/customers/components/Field";
import { parseAmount, type DriverLimitInfo, type JobPanel, type PanelInvoiceRow } from "../model";
import type { PaymentPanelActions } from "./payment-actions";
import { AmountField, DirectionField, MoneyDialogFooter } from "./MoneyFields";
import { MoneyErrors, newKey, useAction } from "./shared";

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
        <MoneyDialogFooter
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

export function InvoiceRowDialog({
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
        <MoneyDialogFooter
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

export function NoInvoiceDialog({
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
        <MoneyDialogFooter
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

export function NumberDialog({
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
        <MoneyDialogFooter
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

export function CorrectRowDialog({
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
        <MoneyDialogFooter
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

export function FeeDialog({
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
        <MoneyDialogFooter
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
