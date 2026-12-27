"use client";

import { useRouter } from "next/navigation";
import { useState } from "react";
import { Badge, Button, Input, Select } from "@/core/ui";
import { t } from "@/core/i18n";
import { Field } from "@/modules/customers/components/Field";
import {
  describeVoucher,
  parseAmount,
  type VoucherErrorKey,
  type VoucherResult,
  type VouchersForJob,
} from "../model";
import { VoucherErrors, newKey } from "./Feedback";
import { GiftList } from "./Gifts";
import "./vouchers.css";
import { useFormats } from "@/core/regional/RegionalProvider";

export interface VoucherJobActions {
  apply: (input: unknown) => Promise<VoucherResult<{ discount: number; name?: string }>>;
  remove: (input: unknown) => Promise<VoucherResult<unknown>>;
}

/** The voucher on the job, what to give off in the billing software, and "Remove voucher". */
function OnJob({
  jobId,
  data,
  money,
  remove,
}: {
  jobId: string;
  data: NonNullable<VouchersForJob["use"]>;
  money: (n: number) => string;
  remove: VoucherJobActions["remove"] | null;
}) {
  const router = useRouter();
  const [open, setOpen] = useState(false);
  const [reason, setReason] = useState("");
  const [key, setKey] = useState(newKey);
  const [errors, setErrors] = useState<VoucherErrorKey[]>([]);
  const [busy, setBusy] = useState(false);
  const submit = async () => {
    if (!remove) return;
    if (!reason.trim()) return setErrors(["reason_required"]);
    setBusy(true);
    const r = await remove({ jobId, reason, requestKey: key });
    setBusy(false);
    setKey(newKey());
    if (!r.ok) return setErrors(r.errors);
    setOpen(false);
    router.refresh();
  };
  return (
    <div className="vch-form">
      <p className="vch-muted">{t("vouchers.job.on", { name: data.name })}</p>
      {data.discount === null ? null : (
        <p className="vch-give">{t("vouchers.job.give", { amount: money(data.discount) })}</p>
      )}
      {data.by ? <p className="vch-muted">{t("vouchers.job.by", { name: data.by })}</p> : null}
      {remove && data.may_remove ? (
        open ? (
          <form
            className="vch-form"
            aria-label={t("vouchers.job.remove")}
            onSubmit={(e) => {
              e.preventDefault();
              void submit();
            }}
          >
            <Field label={t("vouchers.common.reason")}>
              <Input maxLength={300} value={reason} onChange={(e) => setReason(e.target.value)} />
            </Field>
            <div className="vch-actions">
              <Button type="submit" variant="primary" disabled={busy}>
                {t("vouchers.job.removeSave")}
              </Button>
              <Button variant="ghost" onClick={() => setOpen(false)}>
                {t("vouchers.common.cancel")}
              </Button>
            </div>
            <VoucherErrors errors={errors} />
          </form>
        ) : (
          <div className="vch-actions">
            <Button variant="ghost" size="sm" onClick={() => setOpen(true)}>
              {t("vouchers.job.remove")}
            </Button>
          </div>
        )
      ) : null}
    </div>
  );
}

/**
 * The job sheet's voucher card (Phase 3 sections 5.2 and 5.3). Staff pick a voucher open for this
 * job (an automatic one comes already chosen) or type the customer's code, type the bill before
 * discount, and apply. HomeDesk then says how much to give off in the billing software.
 */
export function VoucherJobCard({
  jobId,
  data,
  currency,
  whatsApp = null,
  actions,
}: {
  jobId: string;
  data: VouchersForJob;
  currency: string;
  /** The customer's number for WhatsApp, to tell them what this order gave them. */
  whatsApp?: string | null;
  actions: VoucherJobActions;
}) {
  const formats = useFormats();
  const router = useRouter();
  const money = (n: number) => formats.money(n, currency);
  const auto = data.vouchers.find((v) => v.is_automatic);
  // A voucher the customer was given comes chosen, unless an automatic one is there (DL-6419).
  const given = auto ? null : data.gifts[0];
  const [pick, setPick] = useState(
    auto?.id ?? data.vouchers.find((v) => v.id === given?.voucher_id)?.id ?? "",
  );
  const [code, setCode] = useState(given?.code ?? "");
  const [bill, setBill] = useState("");
  const [key, setKey] = useState(newKey);
  const [errors, setErrors] = useState<VoucherErrorKey[]>([]);
  const [busy, setBusy] = useState(false);

  const canOffer = data.vouchers.length > 0 || data.has_code_vouchers;
  const gave = data.is_open ? [] : data.gifts;
  if (!data.use && !gave.length && (!data.is_open || !canOffer)) return null;

  const submit = async () => {
    const local: VoucherErrorKey[] = [];
    if (!parseAmount(bill)) local.push("amount_invalid");
    if (!code.trim() && !pick) local.push("voucher_pick_required");
    if (local.length) return setErrors(local);
    setBusy(true);
    const r = await actions.apply({
      jobId,
      voucherId: code.trim() ? null : pick,
      code: code.trim() || null,
      billAmount: bill,
      requestKey: key,
    });
    setBusy(false);
    setKey(newKey());
    if (!r.ok) return setErrors(r.errors);
    setErrors([]);
    router.refresh();
  };

  const chosen = data.vouchers.find((v) => v.id === pick);
  return (
    <section className="vch-panel" aria-label={t("vouchers.job.title")}>
      <div className="vch-row">
        <h2 className="vch-title">{t("vouchers.job.title")}</h2>
        {data.is_vip ? (
          <Badge tone="brand" dot={false}>
            {t("vouchers.job.vip")}
          </Badge>
        ) : null}
      </div>
      {data.use ? (
        <OnJob
          jobId={jobId}
          data={data.use}
          money={money}
          remove={data.is_open ? actions.remove : null}
        />
      ) : !data.is_open ? null : data.points_block ? (
        <p className="vch-muted">{t("vouchers.job.pointsBlock")}</p>
      ) : (
        <form
          className="vch-form"
          aria-label={t("vouchers.job.apply")}
          onSubmit={(e) => {
            e.preventDefault();
            void submit();
          }}
        >
          {data.gifts.map((g, i) => (
            <p key={i} className="vch-muted">
              {t(`vouchers.gifts.here.${g.reason}`, { name: g.name, job: g.job_number ?? "" })}
            </p>
          ))}
          {data.vouchers.length ? (
            <Field
              label={t("vouchers.job.pick")}
              hint={chosen ? describeVoucher(chosen, money, t) : undefined}
            >
              <Select
                value={pick}
                onChange={(e) => setPick(e.target.value)}
                options={[
                  { value: "", label: t("vouchers.job.pickNone") },
                  ...data.vouchers.map((v) => ({
                    value: v.id,
                    label: v.is_automatic ? `${v.name} (${t("vouchers.job.automatic")})` : v.name,
                  })),
                ]}
              />
            </Field>
          ) : (
            <p className="vch-muted">{t("vouchers.job.none")}</p>
          )}
          {data.has_code_vouchers ? (
            <Field label={t("vouchers.job.orCode")} hint={t("vouchers.job.codeHint")}>
              <Input
                maxLength={30}
                autoCapitalize="characters"
                value={code}
                onChange={(e) => setCode(e.target.value.toUpperCase())}
              />
            </Field>
          ) : null}
          <Field label={t("vouchers.job.bill")} hint={t("vouchers.job.billHint")}>
            <Input inputMode="decimal" value={bill} onChange={(e) => setBill(e.target.value)} />
          </Field>
          <div className="vch-actions">
            <Button type="submit" variant="primary" disabled={busy}>
              {t("vouchers.job.apply")}
            </Button>
          </div>
          <VoucherErrors errors={errors} />
        </form>
      )}
      {gave.length ? (
        <>
          <h3 className="vch-title">{t("vouchers.gifts.gave")}</h3>
          <GiftList gifts={gave} currency={currency} whatsApp={whatsApp} />
        </>
      ) : null}
    </section>
  );
}
