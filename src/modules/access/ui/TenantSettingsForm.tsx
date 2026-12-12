"use client";

import { useState, type FormEvent } from "react";
import { Button, Field, Input, Select, Toggle } from "@/core/ui";
import { t } from "@/core/i18n";
import { errorKey, postJson } from "./post";
import "./platform.css";

export interface TenantSettingsValues {
  display_name: string;
  legal_name: string;
  currency_code: string;
  time_zone: string;
  phone_country_code: string;
  sign_in_method: "password" | "password_email_otp" | "email_otp";
  idle_sign_out_minutes: number;
  is_own_password_change_allowed: boolean;
}

const METHODS = ["password", "password_email_otp", "email_otp"] as const;

/** Super admin: the tenant settings that only the super admin may change (Phase 1 section 4.2). */
export function TenantSettingsForm({
  tenantId,
  initial,
}: {
  tenantId: string;
  initial: TenantSettingsValues;
}) {
  const [v, setV] = useState(initial);
  const [busy, setBusy] = useState(false);
  const [message, setMessage] = useState<{ ok: boolean; text: string } | null>(null);
  const set = <K extends keyof TenantSettingsValues>(k: K, value: TenantSettingsValues[K]) =>
    setV((old) => ({ ...old, [k]: value }));

  async function submit(e: FormEvent) {
    e.preventDefault();
    setBusy(true);
    setMessage(null);
    const res = await postJson(`/api/platform/tenants/${tenantId}/settings`, { ...v });
    setBusy(false);
    setMessage(
      res.ok
        ? { ok: true, text: t("platform.tenant.saved") }
        : {
            ok: false,
            text: t(
              errorKey(res.data) === "invalid"
                ? "platform.tenant.errors.save"
                : "platform.tenant.errors.unavailable",
            ),
          },
    );
  }

  return (
    <form className="platform-form" onSubmit={submit} noValidate>
      <Field label={t("platform.tenant.displayName")} id="display_name">
        <Input
          id="display_name"
          value={v.display_name}
          maxLength={160}
          onChange={(e) => set("display_name", e.target.value)}
        />
      </Field>
      <Field label={t("platform.tenant.legalName")} id="legal_name">
        <Input
          id="legal_name"
          value={v.legal_name}
          maxLength={160}
          onChange={(e) => set("legal_name", e.target.value)}
        />
      </Field>
      <Field
        label={t("platform.tenant.currency")}
        id="currency_code"
        hint={t("platform.tenant.currencyHint")}
      >
        <Input
          id="currency_code"
          value={v.currency_code}
          maxLength={3}
          autoCapitalize="characters"
          onChange={(e) => set("currency_code", e.target.value.toUpperCase())}
        />
      </Field>
      <Field
        label={t("platform.tenant.timeZone")}
        id="time_zone"
        hint={t("platform.tenant.timeZoneHint")}
      >
        <Input
          id="time_zone"
          value={v.time_zone}
          maxLength={64}
          onChange={(e) => set("time_zone", e.target.value)}
        />
      </Field>
      <Field label={t("platform.tenant.phoneCode")} id="phone_country_code">
        <Input
          id="phone_country_code"
          value={v.phone_country_code}
          maxLength={5}
          inputMode="tel"
          onChange={(e) => set("phone_country_code", e.target.value)}
        />
      </Field>
      <Field
        label={t("platform.tenant.idleMinutes")}
        id="idle_sign_out_minutes"
        hint={t("platform.tenant.idleHint")}
      >
        <Input
          id="idle_sign_out_minutes"
          type="number"
          inputMode="numeric"
          min={Math.min(60, initial.idle_sign_out_minutes)}
          max={43200}
          value={String(v.idle_sign_out_minutes)}
          onChange={(e) => set("idle_sign_out_minutes", Number(e.target.value))}
        />
      </Field>
      <Field label={t("platform.tenant.signInMethod")} id="sign_in_method">
        <Select
          id="sign_in_method"
          value={v.sign_in_method}
          onChange={(e) =>
            set("sign_in_method", e.target.value as TenantSettingsValues["sign_in_method"])
          }
          options={METHODS.map((m) => ({ value: m, label: t(`platform.tenant.methods.${m}`) }))}
        />
      </Field>
      <div className="platform-form__wide">
        <Toggle
          checked={v.is_own_password_change_allowed}
          onChange={(next) => set("is_own_password_change_allowed", next)}
          label={t("platform.tenant.ownPassword")}
          hint={t("platform.tenant.ownPasswordHint")}
        />
      </div>
      <div className="platform-form__wide platform-form__actions">
        <Button type="submit" variant="primary" disabled={busy}>
          {t("platform.tenant.save")}
        </Button>
        {message ? (
          <span
            role={message.ok ? "status" : "alert"}
            className={message.ok ? "platform-row__muted" : "auth-error"}
          >
            {message.text}
          </span>
        ) : null}
      </div>
    </form>
  );
}
