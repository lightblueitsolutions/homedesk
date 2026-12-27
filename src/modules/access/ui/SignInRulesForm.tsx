"use client";
import { answered } from "@/core/idempotency/keyed";

import { useState } from "react";
import { useRouter } from "next/navigation";
import { Field, Input, Select, Toggle } from "@/core/ui";
import { SectionSave } from "@/core/ui/section-save";
import { t } from "@/core/i18n";
import type { AdminResult } from "../admin-model";
import type { SignInRulesInput } from "../server/session-actions";
import { cleanDailyTime, idleToParts, partsToIdle, type IdleUnit } from "../sign-in-rules-model";
import "./admin/admin.css";

export interface SignInRulesValues {
  idleSignOutMinutes: number;
  /** "HH:MM" or null. */
  dailySignOutTime: string | null;
  timeZone: string;
}

/**
 * The Super Admin's sign-out rules (standard 6.1 §5.5, DL-3140): sign out after 1 hour to 30 days
 * of no use, and optionally everyone at a fixed time each day. A company still on an older,
 * shorter limit keeps it until the Super Admin changes it (DL-3111).
 */
export function SignInRulesForm({
  initial,
  save,
}: {
  initial: SignInRulesValues;
  save: (input: SignInRulesInput) => Promise<AdminResult<unknown>>;
}) {
  const router = useRouter();
  const start = idleToParts(initial.idleSignOutMinutes);
  const [amount, setAmount] = useState(start.amount);
  const [unit, setUnit] = useState<IdleUnit>(start.unit);
  const [idleTouched, setIdleTouched] = useState(false);
  const [dailyOn, setDailyOn] = useState(initial.dailySignOutTime !== null);
  const [daily, setDaily] = useState(initial.dailySignOutTime ?? "23:00");
  const [busy, setBusy] = useState(false);
  const [saved, setSaved] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const [stored, setStored] = useState({
    idle: initial.idleSignOutMinutes,
    daily: initial.dailySignOutTime,
  });

  const legacy = stored.idle < 60;
  const minutes = idleTouched ? partsToIdle(amount, unit) : stored.idle;
  const dailyValue = dailyOn ? cleanDailyTime(daily) : null;
  const idleError =
    idleTouched && minutes === null ? t("access.admin.errors.idle_invalid") : undefined;
  const dailyError =
    dailyOn && dailyValue === null ? t("access.signInRules.dailyInvalid") : undefined;

  const dirty = minutes !== stored.idle || dailyValue !== stored.daily;

  async function submit(e: React.FormEvent) {
    e.preventDefault();
    if (busy || minutes === null || (dailyOn && dailyValue === null)) return;
    setBusy(true);
    setSaved(false);
    setError(null);
    const res = await answered(() =>
      save({ idleSignOutMinutes: minutes, dailySignOutTime: dailyValue ?? "" }),
    );
    setBusy(false);
    if (res.ok) {
      setStored({ idle: minutes, daily: dailyValue });
      setSaved(true);
      router.refresh();
    } else {
      setError(t(`access.admin.errors.${res.errors[0] ?? "failed"}`));
    }
  }

  return (
    <form className="adm-panel" onSubmit={submit} noValidate>
      <h2 className="adm-panel__title">{t("access.signInRules.signOutTitle")}</h2>
      {legacy ? (
        <p className="adm-note">{t("access.signInRules.legacy", { minutes: stored.idle })}</p>
      ) : null}
      <div className="adm-grid">
        <Field
          label={t("access.signInRules.idle")}
          hint={t("access.signInRules.idleHint")}
          error={idleError}
          id="sir-idle"
        >
          <Input
            id="sir-idle"
            type="number"
            inputMode="numeric"
            min={1}
            max={unit === "days" ? 30 : 720}
            value={amount}
            invalid={Boolean(idleError)}
            onChange={(e) => {
              setIdleTouched(true);
              setAmount(e.target.value);
            }}
          />
        </Field>
        <Field label={t("access.signInRules.idleUnit")} id="sir-idle-unit">
          <Select
            id="sir-idle-unit"
            value={unit}
            onChange={(e) => {
              setIdleTouched(true);
              setUnit(e.target.value as IdleUnit);
            }}
            options={(["hours", "days"] as const).map((u) => ({
              value: u,
              label: t(`access.signInRules.idleUnits.${u}`),
            }))}
          />
        </Field>
      </div>
      <Toggle
        checked={dailyOn}
        onChange={setDailyOn}
        label={t("access.signInRules.dailyOn")}
        hint={t("access.signInRules.dailyHint", { zone: initial.timeZone })}
      />
      {dailyOn ? (
        <div className="adm-grid">
          <Field label={t("access.signInRules.daily")} error={dailyError} id="sir-daily">
            <Input
              id="sir-daily"
              type="time"
              step={60}
              value={daily}
              invalid={Boolean(dailyError)}
              onChange={(e) => setDaily(e.target.value)}
            />
          </Field>
        </div>
      ) : null}
      <SectionSave
        label={t("access.signInRules.save")}
        submit
        busy={busy}
        saved={saved}
        dirty={dirty}
        disabled={minutes === null || Boolean(dailyError)}
        errors={
          error ? (
            <div className="adm-errors" role="alert">
              <p>{error}</p>
            </div>
          ) : null
        }
      />
    </form>
  );
}
