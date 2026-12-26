"use client";
import { keyedAnswer } from "@/core/idempotency/keyed";
import type { WithKey } from "@/core/idempotency/keyed";

import { useRouter } from "next/navigation";
import { useState } from "react";
import { ActionButton, Badge, Input, Toggle } from "@/core/ui";
import { t } from "@/core/i18n";
import { Field } from "@/modules/customers/components/Field";
import type { VoucherErrorKey, VoucherResult } from "../model";
import { VoucherErrors } from "./Feedback";
import "./vouchers.css";
import { useFormats } from "@/core/regional/RegionalProvider";

/** Customer 360's VIP and VIP since (section 5.3), with the switch for people with "Set VIP". */
export function VipCard({
  customerId,
  isVip,
  vipSince,
  setVip,
}: {
  customerId: string;
  isVip: boolean;
  vipSince: string | null;
  setVip: WithKey<((input: unknown) => Promise<VoucherResult<{ is_vip: boolean }>>) | null>;
}) {
  const formats = useFormats();
  const router = useRouter();
  const [errors, setErrors] = useState<VoucherErrorKey[]>([]);
  const [busy, setBusy] = useState(false);
  const flip = async (on: boolean) => {
    if (!setVip) return;
    setBusy(true);
    const r = await keyedAnswer(setVip, "VipCard.setVip")({ customerId, isVip: on });
    setBusy(false);
    if (!r.ok) return setErrors(r.errors);
    setErrors([]);
    router.refresh();
  };
  return (
    <section className="vch-panel" aria-label={t("vouchers.vip.title")}>
      <div className="vch-row">
        <h2 className="vch-title">{t("vouchers.vip.title")}</h2>
        {isVip ? (
          <Badge tone="brand" dot={false}>
            {t("vouchers.vip.is", { date: formats.date(vipSince) })}
          </Badge>
        ) : (
          <span className="vch-muted">{t("vouchers.vip.not")}</span>
        )}
      </div>
      {setVip ? (
        <Toggle
          actsAtOnce
          checked={isVip}
          onChange={(on) => void flip(on)}
          disabled={busy}
          label={t("vouchers.vip.toggle")}
          hint={t("vouchers.vip.toggleHint")}
        />
      ) : null}
      <VoucherErrors errors={errors} />
    </section>
  );
}

/** Settings: the automatic VIP amount ("Manage loyalty settings"). */
export function VipAmountForm({
  initial,
  save,
}: {
  initial: number | null;
  save: WithKey<(input: unknown) => Promise<VoucherResult<unknown>>>;
}) {
  const router = useRouter();
  const [amount, setAmount] = useState(initial === null ? "" : String(initial));
  const [errors, setErrors] = useState<VoucherErrorKey[]>([]);
  const [saved, setSaved] = useState(false);
  const [busy, setBusy] = useState(false);
  const submit = async () => {
    setSaved(false);
    setBusy(true);
    const r = await keyedAnswer(save, "VipAmountForm.save")({ autoVipSalesAmount: amount });
    setBusy(false);
    if (!r.ok) return setErrors(r.errors);
    setErrors([]);
    setSaved(true);
    router.refresh();
  };
  return (
    <form
      className="vch-panel"
      aria-label={t("vouchers.vip.amountTitle")}
      onSubmit={(e) => {
        e.preventDefault();
        void submit();
      }}
    >
      <h2 className="vch-title">{t("vouchers.vip.amountTitle")}</h2>
      <Field label={t("vouchers.vip.amount")} hint={t("vouchers.vip.amountHint")}>
        <Input inputMode="decimal" value={amount} onChange={(e) => setAmount(e.target.value)} />
      </Field>
      <div className="vch-actions">
        <ActionButton busy={busy} done={saved} type="submit" variant="primary">
          {t("vouchers.common.save")}
        </ActionButton>
      </div>
      <VoucherErrors errors={errors} />
    </form>
  );
}
