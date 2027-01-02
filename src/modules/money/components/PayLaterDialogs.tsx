"use client";

import { useEffect, useRef, useState } from "react";
import { ActionButton, Button, Dialog, Input, Select } from "@/core/ui";
import { t } from "@/core/i18n";
import { HeldFields } from "@/core/ui/held-fields";
import { Field } from "@/modules/customers/components/Field";
import { whatsappUrl } from "@/modules/field/model";
import { parseAmount, type PayLaterCustomer, type PayLaterReminder } from "../model";
import { AmountField } from "./MoneyFields";
import { MoneyErrors, newKey, useAction } from "./shared";
import type { PayLaterActions } from "./PayLater";

// The windows of the Pay Later card. They come after the page (DL-6240).

function DialogFooter({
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

export function LimitDialog({
  data,
  money,
  onClose,
  action,
}: {
  data: PayLaterCustomer;
  money: (n: number) => string;
  onClose: () => void;
  action: PayLaterActions["setLimit"];
}) {
  const [limit, setLimit] = useState(data.own_limit === null ? "" : String(data.own_limit));
  const { busy, errors, run } = useAction();
  const raw = limit.trim();
  const bad = raw !== "" && !/^0+(\.0{1,2})?$/.test(raw) && !parseAmount(raw);
  return (
    <Dialog
      open
      title={t("money.payLater.setLimit")}
      description={t("money.payLater.setLimitHelp", { amount: money(data.default_limit) })}
      onClose={onClose}
      footer={
        <DialogFooter
          busy={busy}
          onClose={onClose}
          label={t("money.common.save")}
          form="money-pl-limit-form"
        />
      }
    >
      <form
        id="money-pl-limit-form"
        className="money-form"
        onSubmit={(e) => {
          e.preventDefault();
          void run(() => action({ customerId: data.customer_id, limit })).then(
            (r) => r !== null && onClose(),
          );
        }}
      >
        <MoneyErrors errors={errors} />
        <Field
          label={t("money.payLater.ownLimit")}
          error={bad ? t("money.errors.amount_invalid") : undefined}
        >
          <Input
            value={limit}
            inputMode="decimal"
            mono
            maxLength={13}
            invalid={bad}
            onChange={(e) => setLimit(e.target.value.replace(/[^0-9.,]/g, ""))}
            autoComplete="off"
          />
        </Field>
      </form>
    </Dialog>
  );
}

export function SettleDialog({
  data,
  money,
  customerName,
  onClose,
  reRead,
  action,
}: {
  data: PayLaterCustomer;
  money: (n: number) => string;
  /** Named when the window opens from a list of customers. */
  customerName?: string | null;
  onClose: () => void;
  /** Where the page keeps its own copy of the list: how to read it again. */
  reRead?: () => void;
  action: PayLaterActions["settle"];
}) {
  const [key] = useState(newKey);
  const [branchId, setBranchId] = useState(data.branches[0]?.id ?? "");
  const cash = data.modes.find((m) => m.is_cash_like) ?? data.modes[0];
  const [modeId, setModeId] = useState(cash?.id ?? "");
  const [amount, setAmount] = useState(String(data.balance));
  const [reference, setReference] = useState("");
  const [collector, setCollector] = useState("me");
  const { busy, errors, run, held } = useAction(true, reRead);
  const collectors = [
    { value: "me", label: t("money.pay.meDesk") },
    ...data.collectors
      .filter((c) => c.branch_id === branchId)
      .map((c) => ({ value: c.staff_id, label: c.name })),
  ];
  return (
    <Dialog
      open
      title={t("money.payLater.settle")}
      description={
        customerName
          ? t("money.payLater.settleHelpNamed", {
              name: customerName,
              amount: money(data.balance),
            })
          : t("money.payLater.settleHelp", { amount: money(data.balance) })
      }
      onClose={onClose}
      footer={
        <DialogFooter
          busy={busy}
          onClose={onClose}
          label={t("money.pay.save")}
          form="money-pl-settle-form"
        />
      }
    >
      <form
        id="money-pl-settle-form"
        className="money-form"
        onSubmit={(e) => {
          e.preventDefault();
          void run(() =>
            action({
              customerId: data.customer_id,
              branchId,
              modeId,
              amount,
              reference: reference || null,
              collectedByStaffId: collector === "me" ? null : collector,
              requestKey: key,
            }),
          ).then((r) => r !== null && onClose());
        }}
      >
        <MoneyErrors errors={errors} />
        <HeldFields held={held}>
          {data.branches.length > 1 ? (
            <Field label={t("money.payLater.settleBranch")} required>
              <Select
                value={branchId}
                onChange={(e) => {
                  setBranchId(e.target.value);
                  setCollector("me");
                }}
                options={data.branches.map((b) => ({ value: b.id, label: b.name }))}
              />
            </Field>
          ) : null}
          <Field label={t("money.pay.mode")} required>
            <Select
              value={modeId}
              onChange={(e) => setModeId(e.target.value)}
              options={data.modes.map((m) => ({ value: m.id, label: m.name }))}
            />
          </Field>
          <AmountField value={amount} onChange={setAmount} />
          <Field label={t("money.pay.collectedBy")}>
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
        </HeldFields>
      </form>
    </Dialog>
  );
}

export function WriteOffDialog({
  data,
  money,
  onClose,
  action,
}: {
  data: PayLaterCustomer;
  money: (n: number) => string;
  onClose: () => void;
  action: PayLaterActions["writeOff"];
}) {
  const [key] = useState(newKey);
  const [amount, setAmount] = useState(String(data.balance));
  const [reason, setReason] = useState("");
  const { busy, errors, run, held } = useAction();
  return (
    <Dialog
      open
      title={t("money.payLater.writeOff")}
      description={t("money.payLater.writeOffHelp", { amount: money(data.balance) })}
      onClose={onClose}
      footer={
        <DialogFooter
          busy={busy}
          onClose={onClose}
          label={t("money.payLater.writeOff")}
          form="money-pl-writeoff-form"
        />
      }
    >
      <form
        id="money-pl-writeoff-form"
        className="money-form"
        onSubmit={(e) => {
          e.preventDefault();
          void run(() =>
            action({ customerId: data.customer_id, amount, reason, requestKey: key }),
          ).then((r) => r !== null && onClose());
        }}
      >
        <MoneyErrors errors={errors} />
        <HeldFields held={held}>
          <AmountField value={amount} onChange={setAmount} />
          <Field label={t("money.common.reason")} required>
            <Input value={reason} maxLength={300} onChange={(e) => setReason(e.target.value)} />
          </Field>
        </HeldFields>
      </form>
    </Dialog>
  );
}

/**
 * The reminder (section 7.3): the workspace's Pay Later reminder template filled in (or a plain
 * fallback), shown first; "Open WhatsApp" then opens a chat. HomeDesk sends nothing itself.
 */
export function ReminderDialog({
  customerId,
  action,
  onClose,
}: {
  customerId: string;
  action: PayLaterActions["remind"];
  onClose: () => void;
}) {
  const [reminder, setReminder] = useState<PayLaterReminder | null>(null);
  const [text, setText] = useState("");
  const { busy, errors, run } = useAction(false);
  // Opening the dialog asks the server once for the filled message (it also notes the reminder).
  const asked = useRef(false);
  useEffect(() => {
    if (asked.current) return;
    asked.current = true;
    void run(() => action(customerId)).then((r) => {
      if (!r) return;
      setReminder(r);
      setText(
        r.text ??
          t("money.payLater.reminderFallback", {
            name: r.customer_name,
            trade: r.trade_name,
            amount: r.amount,
          }),
      );
    });
  }, [action, customerId, run]);
  const url = reminder ? whatsappUrl(reminder.number, text) : null;
  return (
    <Dialog
      open
      title={t("money.payLater.reminderTitle")}
      description={t("money.payLater.reminderHelp")}
      onClose={onClose}
      footer={
        <div className="money-actions money-actions--end">
          <Button variant="ghost" onClick={onClose}>
            {t("money.common.back")}
          </Button>
          {url ? (
            <a
              className="money-submit"
              href={url}
              target="_blank"
              rel="noopener noreferrer"
              onClick={onClose}
            >
              {t("money.payLater.openWhatsApp")}
            </a>
          ) : null}
        </div>
      }
    >
      <div className="money-form" aria-busy={busy}>
        <MoneyErrors errors={errors} />
        {busy && !reminder ? <p className="money-muted">{t("money.common.loading")}</p> : null}
        {reminder ? (
          <>
            {reminder.empty.length ? (
              <p className="money-note money-note--bad">
                {t("money.payLater.reminderEmpty", { parts: reminder.empty.join(", ") })}
              </p>
            ) : null}
            <Field label={t("money.payLater.reminderTitle")}>
              <textarea
                className="money-textarea"
                value={text}
                rows={5}
                maxLength={1000}
                onChange={(e) => setText(e.target.value)}
              />
            </Field>
          </>
        ) : null}
      </div>
    </Dialog>
  );
}
