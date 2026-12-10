"use client";
import { keyed } from "@/core/idempotency/keyed";
import type { WithKey } from "@/core/idempotency/keyed";

import { useMemo, useState } from "react";
import { useRouter } from "next/navigation";
import { Copy } from "lucide-react";
import { Button, Input, Select, Toggle } from "@/core/ui";
import { t } from "@/core/i18n";
import {
  DATE_FORMATS,
  NUMBER_FORMATS,
  TIME_FORMATS,
  formatDate,
  formatNumber,
  formatTime,
  isDateFormat,
  isNumberFormat,
  isTimeFormat,
  type RegionCountry,
  type RegionState,
} from "@/core/regional/formats";
import type { AdminErrorKey, AdminResult } from "../../admin-model";
import type { CompanySettingsInput } from "../../server/admin-actions";
import type { CompanySettings } from "../../server/admin-data";
import { AddressForm } from "@/core/address/AddressForm";
import {
  addressProblems,
  cleanAddress,
  isAddressProblem,
  isEmptyAddress,
  PROBLEM_FIELD,
  type AddressField,
  type AddressParts,
  type AddressProblem,
} from "@/core/address/model";
import { Errors } from "./Errors";
import { Field } from "./Field";
import "./admin.css";

/**
 * Company settings the Owner changes (Phase 1 section 3.2). Legal name, currency, time zone and
 * the phone country code are shown but changed only by HomeDesk support (the super admin).
 * Location history, job rules and rating settings have their own settings screens.
 * Standard v4.1 step 4 (DL-2340..): organisation ID copy button, the support contact (required)
 * and the regional formats, where choosing a country fills in that country's usual formats.
 */
/** A fixed moment for the format preview, so the server and the browser draw the same text. */
const SAMPLE = new Date(Date.UTC(2026, 11, 31, 10, 35, 0));

/**
 * The country code a saved support number was stored with (longest known code first), else the
 * company's own. A number keeps its own code even if the company's code changes later (review S1).
 */
function savedCode(phone: string, companyCode: string, codes: string[]): string {
  if (!phone) return companyCode;
  if (phone.startsWith(companyCode)) return companyCode;
  const known = [...new Set(codes)].sort((a, b) => b.length - a.length);
  return known.find((c) => phone.startsWith(c)) ?? companyCode;
}

export function CompanySettingsForm({
  initial,
  canEdit,
  emailReady,
  save,
  countries,
  states,
}: {
  initial: CompanySettings;
  canEdit: boolean;
  emailReady: boolean;
  save: WithKey<(input: CompanySettingsInput) => Promise<AdminResult<{ ok: true }>>>;
  countries: RegionCountry[];
  states: RegionState[];
}) {
  const router = useRouter();
  const [supportCode] = useState(() =>
    savedCode(
      initial.supportPhone,
      initial.phoneCountryCode,
      countries.map((c) => c.phoneCode),
    ),
  );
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
    supportName: initial.supportName,
    supportEmail: initial.supportEmail,
    supportDigits: initial.supportPhone.slice(supportCode.length),
    countryCode: initial.countryCode,
    stateCode: initial.stateCode,
    timeFormat: initial.timeFormat,
    dateFormat: initial.dateFormat,
    numberFormat: initial.numberFormat,
  });
  const [copied, setCopied] = useState(false);
  const countryOptions = useMemo(
    () =>
      countries
        .map((c) => ({ value: c.code, label: c.name }))
        .sort((a, b) => a.label.localeCompare(b.label, "en")),
    [countries],
  );
  const stateList = states.filter((st) => st.countryCode === v.countryCode);
  const chosen = countries.find((c) => c.code === v.countryCode);
  // The country's usual time zone, phone code or currency differ from the company's: HomeDesk
  // support changes those (DL-183), so say so rather than change them silently.
  const differs =
    chosen &&
    (chosen.timeZone !== initial.timeZone ||
      chosen.phoneCode !== initial.phoneCountryCode ||
      chosen.currencyCode !== initial.currencyCode);
  const preview =
    isTimeFormat(v.timeFormat) && isDateFormat(v.dateFormat) && isNumberFormat(v.numberFormat)
      ? t("access.admin.company.preview", {
          date: formatDate(SAMPLE, { timeZone: initial.timeZone, dateFormat: v.dateFormat }),
          time: formatTime(SAMPLE, { timeZone: initial.timeZone, timeFormat: v.timeFormat }),
          number: formatNumber(100000, { numberFormat: v.numberFormat }),
        })
      : "";

  const chooseCountry = (code: string) => {
    const c = countries.find((x) => x.code === code);
    setV({
      ...v,
      countryCode: code,
      stateCode: "",
      ...(c
        ? { timeFormat: c.timeFormat, dateFormat: c.dateFormat, numberFormat: c.numberFormat }
        : {}),
    });
  };

  const copyId = async () => {
    if (!initial.organisationId) return;
    try {
      await navigator.clipboard.writeText(initial.organisationId);
      setCopied(true);
      window.setTimeout(() => setCopied(false), 2000);
    } catch {
      setCopied(false);
    }
  };
  // Registered address (standard 2.3 / 12.5): starts in the company's country and state.
  const catalogue = useMemo(() => ({ countries, states }), [countries, states]);
  const hadAddress = initial.registeredAddress.line1 !== "";
  const [addr, setAddr] = useState<AddressParts>(() =>
    hadAddress
      ? initial.registeredAddress
      : {
          ...initial.registeredAddress,
          countryCode: initial.countryCode,
          stateCode: initial.stateCode,
        },
  );
  const [addrErrors, setAddrErrors] = useState<Partial<Record<AddressField, AddressProblem>>>({});
  const [errors, setErrors] = useState<AdminErrorKey[]>([]);
  const [saved, setSaved] = useState(false);
  const [busy, setBusy] = useState(false);
  const d = !canEdit;

  const submit = async () => {
    setErrors([]);
    setSaved(false);
    const problems = addressProblems(addr, catalogue, hadAddress);
    setAddrErrors(problems);
    if (Object.keys(problems).length) return;
    setBusy(true);
    const { supportDigits, ...rest } = v;
    const digits = supportDigits.replace(/\D/g, "");
    const r = await keyed(save)({
      ...rest,
      supportPhone: digits ? `${supportCode}${digits}` : "",
      idleSignOutMinutes: Number.parseInt(v.idleSignOutMinutes, 10),
      cashOverdueAfterHours: Number.parseInt(v.cashOverdueAfterHours, 10),
      // Nothing typed and none saved yet: no registered address is sent.
      registeredAddress:
        !hadAddress && isEmptyAddress(addr)
          ? {
              line1: "",
              line2: "",
              line3: "",
              city: "",
              stateCode: "",
              countryCode: "",
              postalCode: "",
            }
          : cleanAddress(addr, catalogue),
    });
    setBusy(false);
    if (r.ok) {
      setSaved(true);
      router.refresh();
    } else {
      const fieldErrors: Partial<Record<AddressField, AddressProblem>> = {};
      for (const e of r.errors) if (isAddressProblem(e)) fieldErrors[PROBLEM_FIELD[e]] = e;
      setAddrErrors(fieldErrors);
      setErrors(r.errors.filter((e) => !isAddressProblem(e)));
    }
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
            <dd className="adm-copy">
              <span className="adm-copy__value">{initial.organisationId ?? "-"}</span>
              {initial.organisationId ? (
                <Button
                  variant="ghost"
                  type="button"
                  icon={<Copy size={14} />}
                  title={t("access.admin.company.copyId")}
                  aria-label={
                    copied ? t("access.admin.company.copied") : t("access.admin.company.copyId")
                  }
                  onClick={() => void copyId()}
                >
                  {copied ? t("access.admin.company.copied") : t("access.admin.company.copy")}
                </Button>
              ) : null}
            </dd>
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
        <h2 className="adm-panel__title">{t("access.admin.company.supportTitle")}</h2>
        <p className="adm-muted">{t("access.admin.company.supportHint")}</p>
        <div className="adm-grid">
          <Field label={t("access.admin.company.supportName")} required>
            <Input
              value={v.supportName}
              maxLength={120}
              disabled={d}
              autoComplete="organization"
              onChange={(e) => setV({ ...v, supportName: e.target.value })}
            />
          </Field>
          <Field label={t("access.admin.company.supportEmail")} required>
            <Input
              type="email"
              inputMode="email"
              value={v.supportEmail}
              maxLength={254}
              disabled={d}
              onChange={(e) => setV({ ...v, supportEmail: e.target.value })}
            />
          </Field>
          <Field
            label={t("access.admin.company.supportPhone")}
            hint={t("access.admin.company.supportPhoneHint", { code: supportCode })}
            required
          >
            <span className="adm-phone">
              <span className="adm-phone__code" aria-hidden="true">
                {supportCode}
              </span>
              <Input
                type="tel"
                inputMode="numeric"
                value={v.supportDigits}
                maxLength={15}
                disabled={d}
                aria-label={t("access.admin.company.supportPhone")}
                onChange={(e) =>
                  setV({ ...v, supportDigits: e.target.value.replace(/[^0-9]/g, "") })
                }
              />
            </span>
          </Field>
        </div>
      </section>

      <section className="adm-panel">
        <h2 className="adm-panel__title">{t("access.admin.company.addressTitle")}</h2>
        {!hadAddress ? <p className="adm-muted">{t("access.admin.company.addressHint")}</p> : null}
        <AddressForm
          value={addr}
          onChange={setAddr}
          errors={addrErrors}
          catalogue={catalogue}
          disabled={d}
          required={hadAddress || !isEmptyAddress(addr)}
        />
      </section>

      <section className="adm-panel">
        <h2 className="adm-panel__title">{t("access.admin.company.regionTitle")}</h2>
        <div className="adm-grid">
          <Field label={t("access.admin.company.country")} required>
            <Select
              value={v.countryCode}
              disabled={d}
              onChange={(e) => chooseCountry(e.target.value)}
              options={countryOptions}
            />
          </Field>
          {stateList.length ? (
            <Field label={t("access.admin.company.state")}>
              <Select
                value={v.stateCode}
                disabled={d}
                onChange={(e) => setV({ ...v, stateCode: e.target.value })}
                options={[
                  { value: "", label: t("access.admin.company.stateNone") },
                  ...stateList.map((st) => ({ value: st.code, label: st.name })),
                ]}
              />
            </Field>
          ) : (
            <Field label={t("access.admin.company.state")}>
              <Input
                value={v.stateCode}
                maxLength={80}
                disabled={d}
                onChange={(e) => setV({ ...v, stateCode: e.target.value })}
              />
            </Field>
          )}
          <Field label={t("access.admin.company.timeFormat")} required>
            <Select
              value={v.timeFormat}
              disabled={d}
              onChange={(e) => setV({ ...v, timeFormat: e.target.value })}
              options={TIME_FORMATS.map((f) => ({
                value: f,
                label: t(`access.admin.company.timeFormats.${f}`),
              }))}
            />
          </Field>
          <Field label={t("access.admin.company.dateFormat")} required>
            <Select
              value={v.dateFormat}
              disabled={d}
              onChange={(e) => setV({ ...v, dateFormat: e.target.value })}
              options={DATE_FORMATS.map((f) => ({
                value: f,
                label: `${f} · ${formatDate(SAMPLE, { timeZone: initial.timeZone, dateFormat: f })}`,
              }))}
            />
          </Field>
          <Field label={t("access.admin.company.numberFormat")} required>
            <Select
              value={v.numberFormat}
              disabled={d}
              onChange={(e) => setV({ ...v, numberFormat: e.target.value })}
              options={NUMBER_FORMATS.map((f) => ({
                value: f,
                label: formatNumber(1234567.89, { numberFormat: f }),
              }))}
            />
          </Field>
        </div>
        {preview ? (
          <p className="adm-note" aria-live="polite">
            {preview}
          </p>
        ) : null}
        {differs && chosen ? (
          <p className="adm-muted">
            {t("access.admin.company.regionDiffers", {
              country: chosen.name,
              zone: chosen.timeZone,
              code: chosen.phoneCode,
              currency: chosen.currencyCode,
            })}
          </p>
        ) : null}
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
