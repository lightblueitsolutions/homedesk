"use client";
import { useMayChange } from "@/core/ui/may-change";
import { answered, keyedAnswer } from "@/core/idempotency/keyed";
import type { WithKey } from "@/core/idempotency/keyed";

import { useRouter } from "next/navigation";
import { useState } from "react";
import { ActionButton, Badge, Button, Input, Toggle } from "@/core/ui";
import { t } from "@/core/i18n";
import { Field } from "@/modules/customers/components/Field";
import {
  describeVoucher,
  type TellStaff,
  type VoucherErrorKey,
  type VoucherResult,
  type VoucherRow,
} from "../model";
import { VoucherErrors } from "./Feedback";
import { VoucherForm, type Named } from "./VoucherForm";
import { useFormats } from "@/core/regional/RegionalProvider";

export interface VoucherScreenActions {
  save: WithKey<(input: unknown) => Promise<VoucherResult<{ id: string }>>>;
  switchOn: WithKey<(input: unknown) => Promise<VoucherResult<unknown>>>;
  makeCoupons: WithKey<(input: unknown) => Promise<VoucherResult<{ made: number }>>>;
  downloadCodes: (input: unknown) => Promise<VoucherResult<{ csv: string }>>;
}

/** Make codes and download them, under a coupon voucher. */
function Coupons({ voucher, actions }: { voucher: VoucherRow; actions: VoucherScreenActions }) {
  const router = useRouter();
  const mayChange = useMayChange();
  const [count, setCount] = useState("50");
  const [errors, setErrors] = useState<VoucherErrorKey[]>([]);
  const [made, setMade] = useState<number | null>(null);
  const [busy, setBusy] = useState(false);
  const make = async () => {
    setBusy(true);
    const r = await keyedAnswer(
      actions.makeCoupons,
      "Coupons.makeCoupons",
    )({ voucherId: voucher.id, count });
    setBusy(false);
    if (!r.ok) return setErrors(r.errors);
    setErrors([]);
    setMade(r.data.made);
    router.refresh();
  };
  const download = async () => {
    const r = await answered(() => actions.downloadCodes({ voucherId: voucher.id }));
    if (!r.ok) return setErrors(r.errors);
    const url = URL.createObjectURL(new Blob([r.data.csv], { type: "text/csv" }));
    const a = document.createElement("a");
    a.href = url;
    a.download = `${voucher.name.replace(/[^\w-]+/g, "-")}-codes.csv`;
    a.click();
    URL.revokeObjectURL(url);
  };
  return (
    <div className="vch-form">
      <div className="vch-form vch-form--row">
        {mayChange ? (
          <Field label={t("vouchers.coupons.count")}>
            <Input inputMode="numeric" value={count} onChange={(e) => setCount(e.target.value)} />
          </Field>
        ) : null}
        <div className="vch-actions">
          {mayChange ? (
            <ActionButton
              busyLabel={t("core.feel.working")}
              doneLabel={false}
              variant="secondary"
              disabled={busy}
              onAction={() => make()}
            >
              {t("vouchers.coupons.make")}
            </ActionButton>
          ) : null}
          {voucher.coupons_made > 0 ? (
            <ActionButton
              busyLabel={t("core.feel.working")}
              doneLabel={false}
              variant="ghost"
              onAction={() => download()}
            >
              {t("vouchers.coupons.download")}
            </ActionButton>
          ) : null}
        </div>
      </div>
      {made !== null ? (
        <p className="vch-ok" role="status">
          {t("vouchers.coupons.made", { n: String(made) })}
        </p>
      ) : null}
      <VoucherErrors errors={errors} />
    </div>
  );
}

/**
 * Settings, Vouchers and coupons (Phase 3 section 5.2): the list with what each voucher has given,
 * its switch, changing it, and making and downloading coupon codes.
 */
export function VoucherScreen({
  vouchers,
  workspaces,
  branches,
  roles,
  named,
  timeZone,
  currency,
  now,
  actions,
  tellStaff = null,
}: {
  vouchers: VoucherRow[];
  workspaces: Named[];
  branches: Named[];
  roles: (Named & { base_key: string | null })[];
  named: Record<string, string>;
  timeZone: string;
  currency: string;
  /** The page's time (server), for "Ended". */
  now: string;
  actions: VoucherScreenActions;
  /** For people who may send announcements: a flash sale can be told to the staff (DL-6417). */
  tellStaff?: TellStaff | null;
}) {
  const formats = useFormats();
  const router = useRouter();
  const mayChange = useMayChange();
  const [editing, setEditing] = useState<VoucherRow | "new" | null>(null);
  const [errors, setErrors] = useState<VoucherErrorKey[]>([]);
  const money = (n: number) => formats.money(n, currency);

  if (editing)
    return (
      <VoucherForm
        initial={editing === "new" ? null : editing}
        workspaces={workspaces}
        branches={branches}
        roles={roles}
        namedMobiles={
          editing === "new"
            ? []
            : editing.named_customer_ids.flatMap((id) => (named[id] ? [named[id]] : []))
        }
        timeZone={timeZone}
        currency={currency}
        save={actions.save}
        tellStaff={tellStaff}
        onDone={() => {
          setEditing(null);
          router.refresh();
        }}
      />
    );

  const flip = async (v: VoucherRow, on: boolean) => {
    const r = await keyedAnswer(
      actions.switchOn,
      "VoucherScreen.switchOn",
    )({ id: v.id, isActive: on });
    if (!r.ok) return setErrors(r.errors);
    setErrors([]);
    router.refresh();
  };

  return (
    <div className="vch-form">
      {mayChange ? (
        <div className="vch-actions">
          <Button variant="primary" onClick={() => setEditing("new")}>
            {t("vouchers.list.new")}
          </Button>
        </div>
      ) : null}
      <VoucherErrors errors={errors} />
      {vouchers.length === 0 ? <p className="vch-muted">{t("vouchers.list.empty")}</p> : null}
      <ul className="vch-list">
        {vouchers.map((v) => {
          const ended = Date.parse(v.valid_to) <= Date.parse(now);
          return (
            <li key={v.id} className="vch-panel">
              <div className="vch-row">
                <h2 className="vch-title">{v.name}</h2>
                <Toggle
                  checked={v.is_active}
                  disabled={!mayChange}
                  onChange={(on) => void flip(v, on)}
                  ariaLabel={`${t("vouchers.list.on")}: ${v.name}`}
                  compact
                />
              </div>
              <p className="vch-num">{describeVoucher(v, money, t)}</p>
              <div className="vch-actions">
                <Badge tone="neutral" dot={false}>
                  {t(`vouchers.how.${v.is_coupon ? "coupon" : v.how_applied}`)}
                </Badge>
                <Badge tone="neutral" dot={false}>
                  {t(`vouchers.audience.${v.audience}`)}
                </Badge>
                {v.weekdays || v.time_from ? (
                  <Badge tone="info" dot={false}>
                    {t("vouchers.list.flash")}
                  </Badge>
                ) : null}
                {v.code ? (
                  <Badge tone="brand" dot={false}>
                    {t("vouchers.list.code", { code: v.code })}
                  </Badge>
                ) : null}
                <Badge tone={ended ? "warn" : "neutral"} dot={false}>
                  {ended
                    ? t("vouchers.list.ended")
                    : t("vouchers.list.until", { date: formats.date(v.valid_to) })}
                </Badge>
              </div>
              <p className="vch-muted">
                {t("vouchers.list.given", {
                  amount: money(v.discount_given),
                  uses: String(v.uses),
                })}
                {v.budget != null
                  ? ` · ${t("vouchers.list.budgetLeft", { amount: money(Math.max(v.budget - v.discount_given, 0)) })}`
                  : ""}
                {v.is_coupon
                  ? ` · ${t("vouchers.list.coupons", { used: String(v.coupons_used), made: String(v.coupons_made) })}`
                  : ""}
              </p>
              {mayChange ? (
                <div className="vch-actions">
                  <Button variant="ghost" size="sm" onClick={() => setEditing(v)}>
                    {t("vouchers.list.edit")}
                  </Button>
                </div>
              ) : null}
              {v.is_coupon ? <Coupons voucher={v} actions={actions} /> : null}
            </li>
          );
        })}
      </ul>
    </div>
  );
}
