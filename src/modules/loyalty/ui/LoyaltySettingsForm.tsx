"use client";
import { keyed } from "@/core/idempotency/keyed";
import type { WithKey } from "@/core/idempotency/keyed";

import { useRouter } from "next/navigation";
import { useState } from "react";
import { ActionButton, Input, Toggle } from "@/core/ui";
import { t } from "@/core/i18n";
import { Field } from "@/modules/customers/components/Field";
import {
  parseMinimum,
  parseMonths,
  parsePercent,
  type LoyaltySettings,
  type PointsErrorKey,
  type PointsResult,
} from "../model";
import { PointsErrors } from "./Feedback";
import "./loyalty.css";

/**
 * Settings, Loyalty points (Phase 3 section 4.1): the switch, the earn percentage, which workspaces
 * earn, Pay Later jobs, expiry (months or never), vouchers with points, and the minimum to use.
 * 1 point = 1 unit of the company's currency, fixed. The customer's code is always needed when SMS
 * can be sent; otherwise a manager uses points without one.
 */
export function LoyaltySettingsForm({
  initial,
  workspaces,
  save,
}: {
  initial: LoyaltySettings;
  workspaces: { id: string; name: string }[];
  save: WithKey<(input: unknown) => Promise<PointsResult<unknown>>>;
}) {
  const router = useRouter();
  const [on, setOn] = useState(initial.is_loyalty_on);
  const [pct, setPct] = useState(String(initial.earn_percent));
  const [off, setOff] = useState<string[]>(initial.no_earn_workspace_ids);
  const [payLater, setPayLater] = useState(initial.is_earn_on_pay_later);
  const [never, setNever] = useState(initial.expiry_months === null);
  const [months, setMonths] = useState(String(initial.expiry_months ?? 12));
  const [withVoucher, setWithVoucher] = useState(initial.is_voucher_with_points);
  const [min, setMin] = useState(String(initial.min_redeem_points));
  const [errors, setErrors] = useState<PointsErrorKey[]>([]);
  const [saved, setSaved] = useState(false);
  const [busy, setBusy] = useState(false);

  const submit = async () => {
    setSaved(false);
    const local: PointsErrorKey[] = [];
    if (parsePercent(pct) === null) local.push("earn_percent_invalid");
    if (!never && parseMonths(months) === null) local.push("expiry_months_invalid");
    if (parseMinimum(min) === null) local.push("amount_invalid");
    if (local.length) return setErrors(local);
    setBusy(true);
    const r = await keyed(save)({
      isLoyaltyOn: on,
      earnPercent: pct,
      noEarnWorkspaceIds: off,
      isEarnOnPayLater: payLater,
      neverExpires: never,
      expiryMonths: months,
      isVoucherWithPoints: withVoucher,
      minRedeemPoints: min,
    });
    setBusy(false);
    if (!r.ok) return setErrors(r.errors);
    setErrors([]);
    setSaved(true);
    router.refresh();
  };

  return (
    <form
      className="pts-panel"
      aria-label={t("loyalty.settings.title")}
      onSubmit={(e) => {
        e.preventDefault();
        void submit();
      }}
    >
      <Toggle
        checked={on}
        onChange={setOn}
        label={t("loyalty.settings.on")}
        hint={t("loyalty.settings.onHint")}
      />
      <div className="pts-form pts-form--row">
        <Field label={t("loyalty.settings.percent")} hint={t("loyalty.settings.percentHint")}>
          <Input inputMode="decimal" value={pct} onChange={(e) => setPct(e.target.value)} />
        </Field>
        <Field label={t("loyalty.settings.minimum")} hint={t("loyalty.settings.minimumHint")}>
          <Input inputMode="decimal" value={min} onChange={(e) => setMin(e.target.value)} />
        </Field>
      </div>

      <fieldset className="pts-form">
        <legend className="pts-title">{t("loyalty.settings.workspaces")}</legend>
        <p className="pts-muted">{t("loyalty.settings.workspacesHint")}</p>
        {workspaces.map((w) => (
          <Toggle
            key={w.id}
            checked={!off.includes(w.id)}
            label={w.name}
            onChange={(earns) =>
              setOff((ids) => (earns ? ids.filter((x) => x !== w.id) : [...ids, w.id]))
            }
          />
        ))}
      </fieldset>

      <Toggle
        checked={payLater}
        onChange={setPayLater}
        label={t("loyalty.settings.payLater")}
        hint={t("loyalty.settings.payLaterHint")}
      />
      <Toggle
        checked={never}
        onChange={setNever}
        label={t("loyalty.settings.never")}
        hint={t("loyalty.settings.neverHint")}
      />
      {never ? null : (
        <Field label={t("loyalty.settings.months")} hint={t("loyalty.settings.monthsHint")}>
          <Input inputMode="numeric" value={months} onChange={(e) => setMonths(e.target.value)} />
        </Field>
      )}
      <Toggle
        checked={withVoucher}
        onChange={setWithVoucher}
        label={t("loyalty.settings.withVoucher")}
        hint={t("loyalty.settings.withVoucherHint")}
      />
      <p className="pts-muted">{t("loyalty.settings.fixed")}</p>
      <div className="pts-actions">
        <ActionButton busy={busy} doneLabel={false} type="submit" variant="primary">
          {t("loyalty.settings.save")}
        </ActionButton>
      </div>
      <PointsErrors errors={errors} />
      {saved ? (
        <p className="pts-ok" role="status">
          {t("loyalty.settings.saved")}
        </p>
      ) : null}
    </form>
  );
}
