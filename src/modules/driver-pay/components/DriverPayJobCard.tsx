"use client";
import { keyedAnswer } from "@/core/idempotency/keyed";
import type { WithKey } from "@/core/idempotency/keyed";

import { useState } from "react";
import { ActionButton, Button, Dialog, Input, Select } from "@/core/ui";
import { t } from "@/core/i18n";
import { HeldFields } from "@/core/ui/held-fields";
import { Field } from "@/modules/customers/components/Field";
import type { DriverPayResult, JobDriverPay, PayoutLine } from "../model";
import { DriverPayErrors, PayoutRow, useAction } from "./shared";
import { useFormats } from "@/core/regional/RegionalProvider";

export interface JobCardActions {
  recordTip: (input: {
    jobId: string;
    modeId: string;
    amount: string;
    reference: string;
    collectedByStaffId: string | null;
    collectedByDriverId: string | null;
    requestKey: string;
  }) => Promise<DriverPayResult<{ id: string }>>;
  enter: (input: {
    jobId: string;
    amount: string;
    reason: string;
    requestKey: string;
  }) => Promise<DriverPayResult<{ id: string }>>;
  override: WithKey<
    (input: {
      payoutId: string;
      amount: string;
      reason: string;
    }) => Promise<DriverPayResult<{ id: string }>>
  >;
}

/**
 * Tips and driver pay on the job page (Phase 2 section 8.3). A tip is its own payment kind: it is not
 * part of the bill, it goes to the driver when their profile passes tips through, and a cash tip
 * enters cash in hand like other cash. The desk sees the driver's pay worked out at dispatch and can
 * change it with a reason before it is approved.
 */
export function DriverPayJobCard({
  data,
  currency,
  actions,
}: {
  data: JobDriverPay;
  currency: string;
  actions: JobCardActions;
}) {
  const formats = useFormats();
  const [tipOpen, setTipOpen] = useState(false);
  const [enterOpen, setEnterOpen] = useState(false);
  const [overrideLine, setOverrideLine] = useState<PayoutLine | null>(null);

  if (!data.lines.length && !data.tips.length && !data.can_record_tip && !data.can_enter_pay)
    return null;

  return (
    <section className="earn-panel" aria-labelledby="driver-pay-title">
      <div className="earn-item__main">
        <h2 id="driver-pay-title" className="earn-section__title">
          {t("driverPay.job.title")}
        </h2>
        <div className="earn-actions">
          {data.can_enter_pay ? (
            <Button variant="secondary" size="sm" onClick={() => setEnterOpen(true)}>
              {t("driverPay.job.enterPay")}
            </Button>
          ) : null}
          {data.can_record_tip && data.modes.length ? (
            <Button variant="secondary" size="sm" onClick={() => setTipOpen(true)}>
              {t("driverPay.job.addTip")}
            </Button>
          ) : null}
        </div>
      </div>

      {data.tips.length ? (
        <div className="earn-group">
          <span className="earn-label">
            {t("driverPay.job.tips", { amount: formats.money(data.tips_total, currency) })}
          </span>
          <ul className="earn-list">
            {data.tips.map((tip) => (
              <li key={tip.id} className="earn-item">
                <div className="earn-item__body">
                  <div className="earn-item__main">
                    <span className="earn-strong">
                      {tip.corrects_payment_id ? t("driverPay.job.tipCorrection") : tip.mode_name}
                    </span>
                    <span
                      className={`earn-amount${Number(tip.signed_amount) < 0 ? " earn-amount--minus" : ""}`}
                    >
                      {formats.money(tip.signed_amount, currency)}
                    </span>
                  </div>
                  <span className="earn-muted">
                    {[
                      tip.collected_by_name
                        ? t("driverPay.job.collectedBy", { name: tip.collected_by_name })
                        : null,
                      tip.reference,
                      tip.reason,
                    ]
                      .filter(Boolean)
                      .join(" · ")}
                  </span>
                </div>
              </li>
            ))}
          </ul>
        </div>
      ) : null}

      {data.lines.length ? (
        <ul className="earn-list">
          {data.lines.map((l) => (
            <PayoutRow
              key={l.id}
              line={l}
              currency={currency}
              actions={
                l.can_override && l.line_kind === "payout" && l.status === "calculated" ? (
                  <Button variant="ghost" size="sm" onClick={() => setOverrideLine(l)}>
                    {t("driverPay.payouts.override")}
                  </Button>
                ) : undefined
              }
            />
          ))}
        </ul>
      ) : null}

      {tipOpen ? (
        <TipDialog data={data} actions={actions} onClose={() => setTipOpen(false)} />
      ) : null}
      {enterOpen ? (
        <EnterPayDialog data={data} actions={actions} onClose={() => setEnterOpen(false)} />
      ) : null}
      {overrideLine ? (
        <OverrideDialog
          line={overrideLine}
          currency={currency}
          actions={actions}
          onClose={() => setOverrideLine(null)}
        />
      ) : null}
    </section>
  );
}

function TipDialog({
  data,
  actions,
  onClose,
}: {
  data: JobDriverPay;
  actions: JobCardActions;
  onClose: () => void;
}) {
  const [modeId, setModeId] = useState(data.modes[0]?.id ?? "");
  const [amount, setAmount] = useState("");
  const [reference, setReference] = useState("");
  // Who has the money: the person recording it, someone on the job, or the external driver.
  const me = data.collectors.find((c) => c.is_me);
  const collectors = [
    { value: "me", label: me ? t("driverPay.job.me") : t("driverPay.job.meDesk") },
    ...data.collectors
      .filter((c) => !c.is_me)
      .map((c) => ({ value: `s:${c.staff_id}`, label: c.name })),
    ...(data.external_driver
      ? [
          {
            value: `d:${data.external_driver.id}`,
            label: t("driverPay.job.driver", { name: data.external_driver.name }),
          },
        ]
      : []),
  ];
  const [collector, setCollector] = useState("me");
  const [requestKey] = useState(() => crypto.randomUUID());
  const { busy, errors, run, held } = useAction();

  return (
    <Dialog
      open
      title={t("driverPay.job.tipTitle")}
      description={t("driverPay.job.tipHint")}
      onClose={onClose}
      footer={
        <div className="earn-actions">
          <Button variant="ghost" onClick={onClose}>
            {t("driverPay.common.cancel")}
          </Button>
          <ActionButton
            variant="primary"
            disabled={busy || !amount.trim() || !modeId}
            onAction={async () => {
              const r = await run(() =>
                actions.recordTip({
                  jobId: data.job_id,
                  modeId,
                  amount,
                  reference,
                  collectedByStaffId: collector.startsWith("s:") ? collector.slice(2) : null,
                  collectedByDriverId: collector.startsWith("d:") ? collector.slice(2) : null,
                  requestKey,
                }),
              );
              if (r) onClose();
            }}
            doneLabel={false}
          >
            {t("driverPay.job.saveTip")}
          </ActionButton>
        </div>
      }
    >
      <div className="dp-tip-form">
        <HeldFields held={held}>
          <Field label={t("driverPay.common.amount")} required>
            <Input
              inputMode="decimal"
              value={amount}
              maxLength={12}
              onChange={(e) => setAmount(e.target.value)}
            />
          </Field>
          <Field label={t("driverPay.job.mode")} required>
            <Select
              value={modeId}
              onChange={(e) => setModeId(e.target.value)}
              options={data.modes.map((m) => ({ value: m.id, label: m.name }))}
            />
          </Field>
          <Field label={t("driverPay.job.collectedByLabel")}>
            <Select
              value={collector}
              onChange={(e) => setCollector(e.target.value)}
              options={collectors}
            />
          </Field>
          <Field label={t("driverPay.job.reference")}>
            <Input
              value={reference}
              maxLength={80}
              onChange={(e) => setReference(e.target.value)}
            />
          </Field>
        </HeldFields>
      </div>
      <DriverPayErrors errors={errors} />
    </Dialog>
  );
}

/** The pay of an outside driver who has no pay profile, typed with a reason (DL-5927). */
function EnterPayDialog({
  data,
  actions,
  onClose,
}: {
  data: JobDriverPay;
  actions: JobCardActions;
  onClose: () => void;
}) {
  const [amount, setAmount] = useState("");
  const [reason, setReason] = useState("");
  const [requestKey] = useState(() => crypto.randomUUID());
  const { busy, errors, run, held } = useAction();
  return (
    <Dialog
      open
      title={t("driverPay.job.enterTitle")}
      description={t("driverPay.job.enterHint", { name: data.external_driver?.name ?? "" })}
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
                actions.enter({ jobId: data.job_id, amount, reason, requestKey }),
              );
              if (r) onClose();
            }}
            doneLabel={false}
          >
            {t("driverPay.common.save")}
          </ActionButton>
        </div>
      }
    >
      <HeldFields held={held}>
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

function OverrideDialog({
  line,
  currency,
  actions,
  onClose,
}: {
  line: PayoutLine;
  currency: string;
  actions: JobCardActions;
  onClose: () => void;
}) {
  const formats = useFormats();
  const [amount, setAmount] = useState("");
  const [reason, setReason] = useState("");
  const { busy, errors, run } = useAction();
  return (
    <Dialog
      open
      title={t("driverPay.payouts.overrideTitle")}
      description={t(`driverPay.payouts.${line.is_entered ? "enteredHint" : "overrideHint"}`, {
        amount: formats.money(line.calculated_amount, currency),
      })}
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
                keyedAnswer(
                  actions.override,
                  "OverrideDialog.override",
                )({ payoutId: line.id, amount, reason }),
              );
              if (r) onClose();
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
  );
}
