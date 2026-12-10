"use client";
import { keyed } from "@/core/idempotency/keyed";
import type { WithKey } from "@/core/idempotency/keyed";

import { useState } from "react";
import { Button, Input, Toggle, ToggleList } from "@/core/ui";
import { t } from "@/core/i18n";
import { Field } from "@/modules/customers/components/Field";
import {
  AUDIENCES,
  HOWS,
  KINDS,
  howOf,
  isoToLocal,
  type Audience,
  type HowApplied,
  type VoucherErrorKey,
  type VoucherKind,
  type VoucherResult,
  type VoucherRow,
} from "../model";
import { Segmented, VoucherErrors } from "./Feedback";

export interface Named {
  id: string;
  name: string;
}

const DAYS = [1, 2, 3, 4, 5, 6, 7] as const;

/**
 * Make or change a voucher (Phase 3 section 5.2): what it takes off, where, for whom, how it is
 * applied, when (with an optional flash sale of days and hours), its limits and who may apply it.
 */
export function VoucherForm({
  initial,
  workspaces,
  branches,
  roles,
  namedMobiles,
  timeZone,
  save,
  onDone,
}: {
  initial: VoucherRow | null;
  workspaces: Named[];
  branches: Named[];
  roles: (Named & { base_key: string | null })[];
  namedMobiles: string[];
  timeZone: string;
  save: WithKey<(input: unknown) => Promise<VoucherResult<{ id: string }>>>;
  onDone: () => void;
}) {
  const now = new Date();
  const inMonth = new Date(now.getTime() + 30 * 86_400_000);
  const [name, setName] = useState(initial?.name ?? "");
  const [kind, setKind] = useState<VoucherKind>(initial?.kind ?? "flat_off");
  const [value, setValue] = useState(initial?.value != null ? String(initial.value) : "");
  const [max, setMax] = useState(initial?.max_discount != null ? String(initial.max_discount) : "");
  const [min, setMin] = useState(
    initial && initial.min_invoice > 0 ? String(initial.min_invoice) : "",
  );
  const [ws, setWs] = useState<string[]>(initial?.workspace_ids ?? workspaces.map((w) => w.id));
  const [br, setBr] = useState<string[]>(initial?.branch_ids ?? branches.map((b) => b.id));
  const [audience, setAudience] = useState<Audience>(initial?.audience ?? "everyone");
  const [mobiles, setMobiles] = useState(namedMobiles.join("\n"));
  const [how, setHow] = useState<HowApplied>(initial ? howOf(initial) : "staff_picks");
  const [code, setCode] = useState(initial?.code ?? "");
  const [from, setFrom] = useState(isoToLocal(initial?.valid_from ?? now.toISOString(), timeZone));
  const [to, setTo] = useState(isoToLocal(initial?.valid_to ?? inMonth.toISOString(), timeZone));
  const [flash, setFlash] = useState(Boolean(initial?.weekdays || initial?.time_from));
  const [days, setDays] = useState<number[]>(initial?.weekdays ?? [...DAYS]);
  const [timeFrom, setTimeFrom] = useState(initial?.time_from?.slice(0, 5) ?? "17:00");
  const [timeTo, setTimeTo] = useState(initial?.time_to?.slice(0, 5) ?? "19:00");
  const [budget, setBudget] = useState(initial?.budget != null ? String(initial.budget) : "");
  const [uses, setUses] = useState(initial?.uses_limit != null ? String(initial.uses_limit) : "");
  const [perCustomer, setPerCustomer] = useState(
    initial ? (initial.per_customer_limit != null ? String(initial.per_customer_limit) : "") : "1",
  );
  const [roleIds, setRoleIds] = useState<string[]>(
    initial?.apply_role_ids ??
      roles
        .filter((r) => r.base_key === "owner" || r.base_key === "branch_manager")
        .map((r) => r.id),
  );
  const [active, setActive] = useState(initial?.is_active ?? true);
  const [errors, setErrors] = useState<VoucherErrorKey[]>([]);
  const [busy, setBusy] = useState(false);
  // A coupon stays a coupon (its codes were handed out); a used voucher keeps its kind (DL-982).
  const lockCoupon = Boolean(initial && (initial.is_coupon || initial.coupons_made > 0));
  const lockKind = Boolean(initial?.is_used);

  const toggleIn = (list: string[], id: string, on: boolean) =>
    on ? [...new Set([...list, id])] : list.filter((x) => x !== id);

  const submit = async () => {
    setBusy(true);
    const r = await keyed(save)({
      id: initial?.id ?? null,
      name,
      kind,
      value,
      maxDiscount: max,
      minInvoice: min,
      workspaceIds: ws,
      branchIds: br,
      audience,
      namedMobiles: mobiles,
      howApplied: how,
      code,
      validFrom: from,
      validTo: to,
      isFlash: flash,
      weekdays: days,
      timeFrom,
      timeTo,
      budget,
      usesLimit: uses,
      perCustomerLimit: perCustomer,
      applyRoleIds: roleIds,
      isActive: active,
    });
    setBusy(false);
    if (!r.ok) return setErrors(r.errors);
    setErrors([]);
    onDone();
  };

  return (
    <form
      className="vch-panel"
      aria-label={t(initial ? "vouchers.form.editTitle" : "vouchers.form.newTitle")}
      onSubmit={(e) => {
        e.preventDefault();
        void submit();
      }}
    >
      <h2 className="vch-title">
        {t(initial ? "vouchers.form.editTitle" : "vouchers.form.newTitle")}
      </h2>
      <Field label={t("vouchers.form.name")} hint={t("vouchers.form.nameHint")}>
        <Input maxLength={120} value={name} onChange={(e) => setName(e.target.value)} />
      </Field>

      <Segmented
        label={t("vouchers.kind.label")}
        value={kind}
        options={KINDS}
        labelOf={(k) => t(`vouchers.kind.${k}`)}
        onChange={setKind}
        disabled={lockKind}
        hint={lockKind ? t("vouchers.form.kindFixed") : undefined}
      />
      {kind === "free_delivery" ? null : (
        <div className="vch-form vch-form--row">
          <Field
            label={t(kind === "percent_off" ? "vouchers.form.percent" : "vouchers.form.amount")}
          >
            <Input inputMode="decimal" value={value} onChange={(e) => setValue(e.target.value)} />
          </Field>
          {kind === "percent_off" ? (
            <Field label={t("vouchers.form.max")} hint={t("vouchers.form.maxHint")}>
              <Input inputMode="decimal" value={max} onChange={(e) => setMax(e.target.value)} />
            </Field>
          ) : null}
        </div>
      )}
      <Field label={t("vouchers.form.min")} hint={t("vouchers.form.minHint")}>
        <Input inputMode="decimal" value={min} onChange={(e) => setMin(e.target.value)} />
      </Field>

      <Segmented
        label={t("vouchers.how.label")}
        value={how}
        options={
          lockCoupon ? (["coupon"] as const) : initial ? HOWS.filter((h) => h !== "coupon") : HOWS
        }
        labelOf={(h) => t(`vouchers.how.${h}`)}
        onChange={setHow}
        hint={t(`vouchers.how.${how}Hint`)}
      />
      {how === "code" ? (
        <Field label={t("vouchers.form.code")} hint={t("vouchers.form.codeHint")}>
          <Input
            maxLength={30}
            autoCapitalize="characters"
            value={code}
            onChange={(e) => setCode(e.target.value.toUpperCase())}
          />
        </Field>
      ) : null}

      <Segmented
        label={t("vouchers.audience.label")}
        value={audience}
        options={AUDIENCES}
        labelOf={(a) => t(`vouchers.audience.${a}`)}
        onChange={setAudience}
        hint={audience === "new_customers" ? t("vouchers.audience.newHint") : undefined}
      />
      {audience === "named" ? (
        <Field label={t("vouchers.audience.namedLabel")} hint={t("vouchers.audience.namedHint")}>
          <textarea
            className="vch-textarea hd-focusable"
            inputMode="numeric"
            value={mobiles}
            onChange={(e) => setMobiles(e.target.value)}
          />
        </Field>
      ) : null}

      <div className="vch-form vch-form--row">
        <Field label={t("vouchers.form.from")} hint={t("vouchers.form.datesHint")}>
          <Input type="datetime-local" value={from} onChange={(e) => setFrom(e.target.value)} />
        </Field>
        <Field label={t("vouchers.form.to")}>
          <Input type="datetime-local" value={to} onChange={(e) => setTo(e.target.value)} />
        </Field>
      </div>
      <Toggle
        checked={flash}
        onChange={setFlash}
        label={t("vouchers.form.flash")}
        hint={t("vouchers.form.flashHint")}
      />
      {flash ? (
        <fieldset className="vch-form">
          <legend className="vch-label">{t("vouchers.form.days")}</legend>
          <ToggleList
            items={DAYS.map((d) => ({
              id: String(d),
              label: t(`vouchers.days.${d}`),
              checked: days.includes(d),
            }))}
            onChange={(id, on) =>
              setDays((list) =>
                on
                  ? [...new Set([...list, Number(id)])].sort()
                  : list.filter((x) => x !== Number(id)),
              )
            }
          />
          <div className="vch-form vch-form--row">
            <Field label={t("vouchers.form.timeFrom")}>
              <Input type="time" value={timeFrom} onChange={(e) => setTimeFrom(e.target.value)} />
            </Field>
            <Field label={t("vouchers.form.timeTo")}>
              <Input type="time" value={timeTo} onChange={(e) => setTimeTo(e.target.value)} />
            </Field>
          </div>
          <p className="vch-muted">{t("vouchers.form.timeHint")}</p>
        </fieldset>
      ) : null}

      <fieldset className="vch-form">
        <legend className="vch-label">{t("vouchers.form.workspaces")}</legend>
        <ToggleList
          items={workspaces.map((w) => ({ id: w.id, label: w.name, checked: ws.includes(w.id) }))}
          onChange={(id, on) => setWs((l) => toggleIn(l, id, on))}
        />
      </fieldset>
      <fieldset className="vch-form">
        <legend className="vch-label">{t("vouchers.form.branches")}</legend>
        <ToggleList
          items={branches.map((b) => ({ id: b.id, label: b.name, checked: br.includes(b.id) }))}
          onChange={(id, on) => setBr((l) => toggleIn(l, id, on))}
        />
      </fieldset>

      <fieldset className="vch-form">
        <legend className="vch-label">{t("vouchers.form.limits")}</legend>
        <div className="vch-form vch-form--row">
          <Field label={t("vouchers.form.budget")} hint={t("vouchers.form.budgetHint")}>
            <Input inputMode="decimal" value={budget} onChange={(e) => setBudget(e.target.value)} />
          </Field>
          <Field label={t("vouchers.form.uses")} hint={t("vouchers.form.usesHint")}>
            <Input inputMode="numeric" value={uses} onChange={(e) => setUses(e.target.value)} />
          </Field>
          <Field label={t("vouchers.form.perCustomer")} hint={t("vouchers.form.perCustomerHint")}>
            <Input
              inputMode="numeric"
              value={perCustomer}
              onChange={(e) => setPerCustomer(e.target.value)}
            />
          </Field>
        </div>
      </fieldset>

      <fieldset className="vch-form">
        <legend className="vch-label">{t("vouchers.form.roles")}</legend>
        <p className="vch-muted">{t("vouchers.form.rolesHint")}</p>
        <ToggleList
          items={roles
            .filter((r) => r.base_key !== "owner")
            .map((r) => ({ id: r.id, label: r.name, checked: roleIds.includes(r.id) }))}
          onChange={(id, on) => setRoleIds((l) => toggleIn(l, id, on))}
        />
      </fieldset>

      <Toggle checked={active} onChange={setActive} label={t("vouchers.form.active")} />
      <div className="vch-actions">
        <Button type="submit" variant="primary" disabled={busy}>
          {t("vouchers.form.save")}
        </Button>
        <Button variant="ghost" onClick={onDone}>
          {t("vouchers.common.cancel")}
        </Button>
      </div>
      <VoucherErrors errors={errors} />
    </form>
  );
}
