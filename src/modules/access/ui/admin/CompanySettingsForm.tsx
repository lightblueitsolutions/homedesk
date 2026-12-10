"use client";
import { keyed } from "@/core/idempotency/keyed";
import type { WithKey } from "@/core/idempotency/keyed";

import { useState } from "react";
import { useRouter } from "next/navigation";
import { Button, Input, Select, Toggle } from "@/core/ui";
import { t } from "@/core/i18n";
import type { AdminErrorKey, AdminResult } from "../../admin-model";
import type { CompanySettingsInput } from "../../server/admin-actions";
import type { CompanySettings } from "../../server/admin-data";
import { Errors } from "./Errors";
import { Field } from "./Field";
import "./admin.css";

/**
 * Company settings the Owner changes (Phase 1 section 3.2). Legal name, currency, time zone and
 * the phone country code are shown but changed only by HomeDesk support (the super admin).
 * Location history, job rules and rating settings have their own settings screens.
 */
export function CompanySettingsForm({
  initial,
  canEdit,
  emailReady,
  save,
}: {
  initial: CompanySettings;
  canEdit: boolean;
  emailReady: boolean;
  save: WithKey<(input: CompanySettingsInput) => Promise<AdminResult<{ ok: true }>>>;
}) {
  const router = useRouter();
  const [v, setV] = useState({
    displayName: initial.displayName,
    customerLabelSingular: initial.customerLabelSingular,
    customerLabelPlural: initial.customerLabelPlural,
    frontDeskLabel: initial.frontDeskLabel,
    signInMethod: initial.signInMethod,
    isOwnPasswordChangeAllowed: initial.isOwnPasswordChangeAllowed,
    idleSignOutMinutes: String(initial.idleSignOutMinutes),
    isFrontDeskHubTenantWide: initial.isFrontDeskHubTenantWide,
    isContactSharingOn: initial.isContactSharingOn,
    cashOverdueAfterHours: String(initial.cashOverdueAfterHours),
    externalDriverCashLimitAmount: initial.externalDriverCashLimitAmount,
    cancellationControl: initial.cancellationControl,
  });
  const [errors, setErrors] = useState<AdminErrorKey[]>([]);
  const [saved, setSaved] = useState(false);
  const [busy, setBusy] = useState(false);
  const d = !canEdit;

  const submit = async () => {
    setBusy(true);
    setErrors([]);
    setSaved(false);
    const r = await keyed(save)({
      ...v,
      idleSignOutMinutes: Number.parseInt(v.idleSignOutMinutes, 10),
      cashOverdueAfterHours: Number.parseInt(v.cashOverdueAfterHours, 10),
    });
    setBusy(false);
    if (r.ok) {
      setSaved(true);
      router.refresh();
    } else setErrors(r.errors);
  };

  return (
    <form
      className="app-stack"
      onSubmit={(e) => {
        e.preventDefault();
        void submit();
      }}
    >
      <section className="adm-panel">
        <h2 className="adm-panel__title">{t("access.admin.company.fixedTitle")}</h2>
        <dl className="adm-facts">
          <div>
            <dt>{t("access.admin.company.legalName")}</dt>
            <dd>{initial.legalName}</dd>
          </div>
          <div>
            <dt>{t("access.admin.company.organisationId")}</dt>
            <dd>{initial.organisationId ?? "-"}</dd>
          </div>
          <div>
            <dt>{t("access.admin.company.currency")}</dt>
            <dd>{initial.currencyCode}</dd>
          </div>
          <div>
            <dt>{t("access.admin.company.timeZone")}</dt>
            <dd>{initial.timeZone}</dd>
          </div>
          <div>
            <dt>{t("access.admin.company.phoneCode")}</dt>
            <dd>{initial.phoneCountryCode}</dd>
          </div>
        </dl>
        <p className="adm-muted">{t("access.admin.company.fixedHint")}</p>
      </section>

      <section className="adm-panel">
        <h2 className="adm-panel__title">{t("access.admin.company.namesTitle")}</h2>
        <div className="adm-grid">
          <Field label={t("access.admin.company.displayName")} required>
            <Input
              value={v.displayName}
              maxLength={120}
              disabled={d}
              onChange={(e) => setV({ ...v, displayName: e.target.value })}
            />
          </Field>
          <Field
            label={t("access.admin.company.labelSingular")}
            hint={t("access.admin.company.labelHint")}
          >
            <Input
              value={v.customerLabelSingular}
              maxLength={40}
              disabled={d}
              onChange={(e) => setV({ ...v, customerLabelSingular: e.target.value })}
            />
          </Field>
          <Field label={t("access.admin.company.labelPlural")}>
            <Input
              value={v.customerLabelPlural}
              maxLength={40}
              disabled={d}
              onChange={(e) => setV({ ...v, customerLabelPlural: e.target.value })}
            />
          </Field>
          <Field label={t("access.admin.company.deskLabel")}>
            <Input
              value={v.frontDeskLabel}
              maxLength={40}
              disabled={d}
              onChange={(e) => setV({ ...v, frontDeskLabel: e.target.value })}
            />
          </Field>
        </div>
      </section>

      <section className="adm-panel">
        <h2 className="adm-panel__title">{t("access.admin.company.signInTitle")}</h2>
        <div className="adm-grid">
          <Field
            label={t("access.admin.company.signInMethod")}
            hint={
              emailReady
                ? t("access.admin.company.signInHint")
                : t("access.admin.company.signInEmailNotReady")
            }
          >
            <Select
              value={v.signInMethod}
              disabled={d}
              onChange={(e) =>
                setV({ ...v, signInMethod: e.target.value as CompanySettings["signInMethod"] })
              }
              options={[
                { value: "password", label: t("access.admin.company.methods.password") },
                {
                  value: "password_email_otp",
                  label: t("access.admin.company.methods.password_email_otp"),
                },
                { value: "email_otp", label: t("access.admin.company.methods.email_otp") },
              ]}
            />
          </Field>
          <Field label={t("access.admin.company.idle")} hint={t("access.admin.company.idleHint")}>
            <Input
              type="number"
              inputMode="numeric"
              min={5}
              max={480}
              value={v.idleSignOutMinutes}
              disabled={d}
              onChange={(e) => setV({ ...v, idleSignOutMinutes: e.target.value })}
            />
          </Field>
        </div>
        <Toggle
          checked={v.isOwnPasswordChangeAllowed}
          disabled={d}
          onChange={(on) => setV({ ...v, isOwnPasswordChangeAllowed: on })}
          label={t("access.admin.company.ownPassword")}
          hint={t("access.admin.company.ownPasswordHint")}
        />
      </section>

      <section className="adm-panel">
        <h2 className="adm-panel__title">{t("access.admin.company.workTitle")}</h2>
        <Toggle
          checked={v.isFrontDeskHubTenantWide}
          disabled={d}
          onChange={(on) => setV({ ...v, isFrontDeskHubTenantWide: on })}
          label={t("access.admin.company.hub")}
          hint={t("access.admin.company.hubHint")}
        />
        <Toggle
          checked={v.isContactSharingOn}
          disabled={d}
          onChange={(on) => setV({ ...v, isContactSharingOn: on })}
          label={t("access.admin.company.contactSharing")}
          hint={t("access.admin.company.contactSharingHint")}
        />
        <div className="adm-grid">
          <Field label={t("access.admin.company.cancellation")}>
            <Select
              value={v.cancellationControl}
              disabled={d}
              onChange={(e) =>
                setV({
                  ...v,
                  cancellationControl: e.target.value as CompanySettings["cancellationControl"],
                })
              }
              options={[
                {
                  value: "any_staff_with_reason",
                  label: t("access.admin.company.cancelAny"),
                },
                { value: "needs_approval", label: t("access.admin.company.cancelApproval") },
                {
                  value: "needs_customer_code",
                  label: t("access.admin.company.cancelCustomerCode"),
                },
              ]}
            />
          </Field>
          <Field
            label={t("access.admin.company.overdue")}
            hint={t("access.admin.company.overdueHint")}
          >
            <Input
              type="number"
              inputMode="numeric"
              min={1}
              max={72}
              value={v.cashOverdueAfterHours}
              disabled={d}
              onChange={(e) => setV({ ...v, cashOverdueAfterHours: e.target.value })}
            />
          </Field>
          <Field
            label={t("access.admin.company.driverLimit", { currency: initial.currencyCode })}
            hint={t("access.admin.company.driverLimitHint")}
          >
            <Input
              inputMode="decimal"
              value={v.externalDriverCashLimitAmount}
              maxLength={12}
              disabled={d}
              onChange={(e) => setV({ ...v, externalDriverCashLimitAmount: e.target.value })}
            />
          </Field>
        </div>
        <p className="adm-muted">{t("access.admin.company.otherScreens")}</p>
      </section>

      <Errors errors={errors} />
      {saved ? (
        <p className="adm-note" role="status">
          {t("access.admin.saved")}
        </p>
      ) : null}
      {canEdit ? (
        <div className="adm-buttons">
          <Button variant="primary" type="submit" disabled={busy}>
            {t("access.admin.save")}
          </Button>
        </div>
      ) : (
        <p className="adm-muted">{t("access.admin.company.ownerOnly")}</p>
      )}
    </form>
  );
}
