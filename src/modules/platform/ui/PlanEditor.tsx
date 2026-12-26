"use client";

import { useRouter } from "next/navigation";
import { useState, type FormEvent } from "react";
import { ActionButton, Button, Field, Input, SavedSignal, Toggle, isSavedNote } from "@/core/ui";
import { t } from "@/core/i18n";
import { errorKey, postJson } from "@/modules/access/ui/post";
import { MODULE_KEYS, REQUIRED_MODULE_KEYS, priceInput, type PlanRow } from "../model";
import "./platform-console.css";
import { isBuiltModule } from "@/core/modules/built";

// Super admin: edit one plan (Phase 4 section 6): name, branches included, prices, offered or not,
// and which modules it holds. Empty price boxes mean "Not set". The database refuses a required
// module switched off and logs every change.

const PRICE_KEYS = [
  ["monthly_price", "monthlyPrice", "monthly"],
  ["yearly_price", "yearlyPrice", "yearly"],
  ["extra_branch_monthly_price", "extraBranchMonthlyPrice", "extraMonthly"],
  ["extra_branch_yearly_price", "extraBranchYearlyPrice", "extraYearly"],
] as const;

async function send(values: Record<string, unknown>) {
  const res = await postJson("/api/platform/subscription/set_plan", { values });
  return res.ok ? null : t(`platform.controls.errors.${errorKey(res.data)}`, { from: "" });
}

export function PlanEditor({ plan }: { plan: PlanRow }) {
  const router = useRouter();
  const [open, setOpen] = useState(false);
  const [busy, setBusy] = useState(false);
  const [msg, setMsg] = useState<{ ok: boolean; text: string } | null>(null);
  const [name, setName] = useState(plan.name);
  const [branches, setBranches] = useState(plan.branchesIncluded?.toString() ?? "");
  const [prices, setPrices] = useState<Record<string, string>>(
    Object.fromEntries(PRICE_KEYS.map(([k, f]) => [k, plan[f]?.toString() ?? ""])),
  );
  const [active, setActive] = useState(plan.isActive);
  const [mods, setMods] = useState<Record<string, boolean>>(
    Object.fromEntries(MODULE_KEYS.map((k) => [k, Boolean(plan.modules[k])])),
  );

  if (!open) {
    return (
      <Button type="button" variant="secondary" size="sm" onClick={() => setOpen(true)}>
        {t("platform.plans.edit")}
      </Button>
    );
  }

  async function submit(e: FormEvent) {
    e.preventDefault();
    const values: Record<string, unknown> = { plan_key: plan.planKey, name, is_active: active };
    for (const [k] of PRICE_KEYS) {
      const v = priceInput(prices[k] ?? "");
      if (v === undefined)
        return setMsg({ ok: false, text: t("platform.controls.errors.invalid") });
      values[k] = v;
    }
    const b = branches.trim();
    if (b !== "" && !/^\d{1,4}$/.test(b))
      return setMsg({ ok: false, text: t("platform.controls.errors.invalid") });
    values.branches_included = b === "" ? null : Number(b);
    values.modules = mods;
    setBusy(true);
    setMsg(null);
    const error = await send(values);
    setBusy(false);
    if (error) return setMsg({ ok: false, text: error });
    setMsg({ ok: true, text: t("platform.plans.saved") });
    router.refresh();
  }

  return (
    <form
      className="platform-form"
      onSubmit={submit}
      noValidate
      aria-label={t("platform.plans.editTitle", { plan: plan.name })}
    >
      <Field label={t("platform.plans.name")} id={`pl-${plan.planKey}-name`}>
        <Input
          id={`pl-${plan.planKey}-name`}
          value={name}
          maxLength={60}
          onChange={(e) => setName(e.target.value)}
        />
      </Field>
      <Field
        label={t("platform.plans.branchesIncluded")}
        hint={t("platform.plans.priceHint")}
        id={`pl-${plan.planKey}-br`}
      >
        <Input
          id={`pl-${plan.planKey}-br`}
          inputMode="numeric"
          value={branches}
          maxLength={4}
          onChange={(e) => setBranches(e.target.value.replace(/\D/g, ""))}
        />
      </Field>
      {PRICE_KEYS.map(([k, , label]) => (
        <Field
          key={k}
          label={t(`platform.plans.${label}`)}
          hint={t("platform.plans.priceHint")}
          id={`pl-${plan.planKey}-${k}`}
        >
          <Input
            id={`pl-${plan.planKey}-${k}`}
            inputMode="decimal"
            value={prices[k] ?? ""}
            maxLength={14}
            onChange={(e) => setPrices({ ...prices, [k]: e.target.value })}
          />
        </Field>
      ))}
      <div className="platform-form__wide">
        <Toggle label={t("platform.plans.active")} checked={active} onChange={setActive} />
      </div>
      <div className="platform-form__wide">
        {MODULE_KEYS.filter(isBuiltModule).map((k) =>
          REQUIRED_MODULE_KEYS.includes(k) ? (
            <p key={k} className="pc-list__item">
              <span>{t(`platform.modules.${k}`)}</span>
              <span className="pc-muted">{t("platform.plans.requiredModule")}</span>
            </p>
          ) : (
            <Toggle
              key={k}
              label={t(`platform.modules.${k}`)}
              checked={Boolean(mods[k])}
              onChange={(on) => setMods({ ...mods, [k]: on })}
            />
          ),
        )}
      </div>
      {/* "Saved." is the green tick (SavedSignal); refusals and other news stay in words. */}
      <SavedSignal show={isSavedNote(msg)} message={msg?.text} />
      {msg && !isSavedNote(msg) ? (
        <p
          className={`platform-form__wide ${msg.ok ? "pc-ok" : "pc-error"}`}
          role={msg.ok ? "status" : "alert"}
        >
          {msg.text}
        </p>
      ) : null}
      <div className="platform-form__actions platform-form__wide">
        <ActionButton busy={busy} doneLabel={false} type="submit" variant="primary">
          {t("platform.plans.save")}
        </ActionButton>
        <Button type="button" variant="ghost" onClick={() => setOpen(false)}>
          {t("platform.plans.cancel")}
        </Button>
      </div>
    </form>
  );
}

/** The platform default SMS credit price (Phase 4 section 8). */
export function DefaultSmsPrice() {
  const router = useRouter();
  const [price, setPrice] = useState("");
  const [busy, setBusy] = useState(false);
  const [msg, setMsg] = useState<{ ok: boolean; text: string } | null>(null);
  async function submit(e: FormEvent) {
    e.preventDefault();
    const v = priceInput(price);
    if (v === undefined || v === null)
      return setMsg({ ok: false, text: t("platform.controls.errors.invalid") });
    setBusy(true);
    const res = await postJson("/api/platform/subscription/set_sms_default", {
      values: { price: v },
    });
    setBusy(false);
    if (!res.ok)
      return setMsg({
        ok: false,
        text: t(`platform.controls.errors.${errorKey(res.data)}`, { from: "" }),
      });
    setPrice("");
    setMsg({ ok: true, text: t("platform.controls.saved") });
    router.refresh();
  }
  return (
    <form className="platform-form pc-card" onSubmit={submit} noValidate>
      <Field label={t("platform.plans.defaultSms")} id="pl-sms-default">
        <Input
          id="pl-sms-default"
          inputMode="decimal"
          value={price}
          maxLength={10}
          onChange={(e) => setPrice(e.target.value)}
        />
      </Field>
      {/* "Saved." is the green tick (SavedSignal); refusals and other news stay in words. */}
      <SavedSignal show={isSavedNote(msg)} message={msg?.text} />
      {msg && !isSavedNote(msg) ? (
        <p
          className={`platform-form__wide ${msg.ok ? "pc-ok" : "pc-error"}`}
          role={msg.ok ? "status" : "alert"}
        >
          {msg.text}
        </p>
      ) : null}
      <div className="platform-form__actions platform-form__wide">
        <ActionButton busy={busy} doneLabel={false} type="submit" variant="primary">
          {t("platform.plans.defaultSmsSave")}
        </ActionButton>
      </div>
    </form>
  );
}
