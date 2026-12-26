"use client";
import { keyed } from "@/core/idempotency/keyed";
import type { WithKey } from "@/core/idempotency/keyed";

import { useMemo, useState, type FormEvent } from "react";
import { useRouter } from "next/navigation";
import { Copy } from "lucide-react";
import { ActionButton, Input, SectionSave, Select, Toggle } from "@/core/ui";
import { t } from "@/core/i18n";
import { PhoneInput } from "@/core/phone/PhoneInput";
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
import { adminErrorText, type AdminErrorKey, type AdminResult } from "../../admin-model";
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

/** The sections that save on their own, in screen order, and the boxes each one owns. */
const SECTION_IDS = ["support", "address", "region", "names", "signIn", "work"] as const;
type SectionId = (typeof SECTION_IDS)[number];
type Draft = {
  displayName: string;
  customerLabelSingular: string;
  customerLabelPlural: string;
  frontDeskLabel: string;
  signInMethod: CompanySettings["signInMethod"];
  isOwnPasswordChangeAllowed: boolean;
  idleSignOutMinutes: string;
  isFrontDeskHubTenantWide: boolean;
  isContactSharingOn: boolean;
  cashOverdueAfterHours: string;
  externalDriverCashLimitAmount: string;
  cancellationControl: CompanySettings["cancellationControl"];
  supportName: string;
  supportEmail: string;
  supportPhone: string;
  countryCode: string;
  stateCode: string;
  timeFormat: string;
  dateFormat: string;
  numberFormat: string;
};
const SECTION_FIELDS: Record<Exclude<SectionId, "address">, Array<keyof Draft>> & {
  address: Array<keyof Draft>;
} = {
  support: ["supportName", "supportEmail", "supportPhone"],
  address: [],
  region: ["countryCode", "stateCode", "timeFormat", "dateFormat", "numberFormat"],
  names: ["displayName", "customerLabelSingular", "customerLabelPlural", "frontDeskLabel"],
  signIn: ["idleSignOutMinutes", "isOwnPasswordChangeAllowed"],
  work: [
    "isFrontDeskHubTenantWide",
    "isContactSharingOn",
    "cancellationControl",
    "cashOverdueAfterHours",
    "externalDriverCashLimitAmount",
  ],
};
const SECTION_TITLE: Record<SectionId, string> = {
  support: "supportTitle",
  address: "addressTitle",
  region: "regionTitle",
  names: "namesTitle",
  signIn: "signInTitle",
  work: "workTitle",
};
/** Which section a refusal belongs to, when it names one box (null: the whole save). */
function sectionOfError(e: AdminErrorKey): SectionId | null {
  if (e.startsWith("support_")) return "support";
  if (e.startsWith("address_")) return "address";
  return null;
}
type SectionStatus = { busy: boolean; saved: boolean; errors: AdminErrorKey[]; fix: boolean };

export function CompanySettingsForm({
  initial,
  canEdit,
  save,
  countries,
  states,
}: {
  initial: CompanySettings;
  canEdit: boolean;
  save: WithKey<(input: CompanySettingsInput) => Promise<AdminResult<{ ok: true }>>>;
  countries: RegionCountry[];
  states: RegionState[];
}) {
  const router = useRouter();
  const [v, setV] = useState<Draft>({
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
    // A saved number keeps its own code even if the company's code changes later (review S1):
    // the shared phone box shows the code stored with it.
    supportPhone: initial.supportPhone,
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
  const hadSavedAddress = initial.registeredAddress.line1 !== "";
  const [addr, setAddr] = useState<AddressParts>(() =>
    hadSavedAddress
      ? initial.registeredAddress
      : {
          ...initial.registeredAddress,
          countryCode: initial.countryCode,
          stateCode: initial.stateCode,
        },
  );
  const [addrErrors, setAddrErrors] = useState<Partial<Record<AddressField, AddressProblem>>>({});
  // What the server holds now. Each section sends its own boxes over these, so saving one section
  // never sends (or loses) half-typed changes in another (Ibrahim, 13 Dec 2026, DL-4720).
  const [base, setBase] = useState(v);
  const [baseAddr, setBaseAddr] = useState<AddressParts>(addr);
  const [status, setStatus] = useState<Record<SectionId, SectionStatus>>(() => {
    const r = {} as Record<SectionId, SectionStatus>;
    for (const id of SECTION_IDS) r[id] = { busy: false, saved: false, errors: [], fix: false };
    return r;
  });
  const d = !canEdit;
  const hadAddress = baseAddr.line1 !== "";
  const setOne = (id: SectionId, next: Partial<SectionStatus>) =>
    setStatus((st) => ({ ...st, [id]: { ...st[id], ...next } }));
  const isDirty = (id: SectionId) =>
    id === "address"
      ? (Object.keys(addr) as Array<keyof AddressParts>).some((k) => addr[k] !== baseAddr[k])
      : SECTION_FIELDS[id].some((k) => v[k] !== base[k]);

  const saveSection = async (id: SectionId) => {
    setOne(id, { saved: false, errors: [], fix: false });
    if (id === "address") {
      const problems = addressProblems(addr, catalogue, hadAddress);
      setAddrErrors(problems);
      if (Object.keys(problems).length) {
        setOne(id, { fix: true });
        return;
      }
    }
    const next = { ...base };
    if (id !== "address") for (const k of SECTION_FIELDS[id]) Object.assign(next, { [k]: v[k] });
    const sendAddr = id === "address" ? addr : baseAddr;
    setOne(id, { busy: true });
    const r = await keyed(save)({
      ...next,
      idleSignOutMinutes: Number.parseInt(next.idleSignOutMinutes, 10),
      cashOverdueAfterHours: Number.parseInt(next.cashOverdueAfterHours, 10),
      // Nothing typed and none saved yet: no registered address is sent.
      registeredAddress:
        !hadAddress && isEmptyAddress(sendAddr)
          ? {
              line1: "",
              line2: "",
              line3: "",
              city: "",
              stateCode: "",
              countryCode: "",
              postalCode: "",
            }
          : cleanAddress(sendAddr, catalogue),
    });
    if (r.ok) {
      setBase(next);
      if (id === "address") setBaseAddr(addr);
      setOne(id, { busy: false, saved: true });
      router.refresh();
    } else {
      const fieldErrors: Partial<Record<AddressField, AddressProblem>> = {};
      for (const e of r.errors) if (isAddressProblem(e)) fieldErrors[PROBLEM_FIELD[e]] = e;
      if (id === "address") setAddrErrors(fieldErrors);
      setOne(id, {
        busy: false,
        errors: r.errors.filter((e) => id === "address" || !isAddressProblem(e)),
        fix: id === "address" && Object.keys(fieldErrors).length > 0,
      });
    }
  };

  /** The Save row of one section, with its own Saved / not saved yet / refusal message. */
  const saveRow = (id: SectionId) => {
    if (!canEdit) return null;
    const st = status[id];
    const elsewhere = st.errors.some((e) => sectionOfError(e) !== null && sectionOfError(e) !== id);
    return (
      <SectionSave
        label={t(`access.admin.company.saveSection.${id}`)}
        submit
        busy={st.busy}
        saved={st.saved}
        dirty={isDirty(id)}
        errors={
          st.errors.length || st.fix ? (
            <div className="adm-errors" role="alert">
              {st.fix ? <p>{t("shell.sectionSave.fixAbove")}</p> : null}
              {st.errors
                .filter((e) => !isAddressProblem(e))
                .map((e) => (
                  <p key={e}>{adminErrorText(e)}</p>
                ))}
              {elsewhere ? (
                <p>
                  {t("shell.sectionSave.otherSection", {
                    section: t(
                      `access.admin.company.${SECTION_TITLE[sectionOfError(st.errors.find((e) => sectionOfError(e) !== null && sectionOfError(e) !== id)!)!]}`,
                    ),
                  })}
                </p>
              ) : null}
            </div>
          ) : null
        }
      />
    );
  };
  const formOf = (id: SectionId) => ({
    className: "adm-panel",
    "aria-labelledby": `company-${id}-title`,
    onSubmit: (e: FormEvent) => {
      e.preventDefault();
      void saveSection(id);
    },
  });

  return (
    <div className="app-stack">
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
                <ActionButton
                  busyLabel={t("core.feel.working")}
                  doneLabel={false}
                  variant="ghost"
                  type="button"
                  icon={<Copy size={14} />}
                  title={t("access.admin.company.copyId")}
                  aria-label={
                    copied ? t("access.admin.company.copied") : t("access.admin.company.copyId")
                  }
                  onAction={() => copyId()}
                >
                  {copied ? t("access.admin.company.copied") : t("access.admin.company.copy")}
                </ActionButton>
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

      <form {...formOf("support")}>
        <h2 className="adm-panel__title" id="company-support-title">
          {t("access.admin.company.supportTitle")}
        </h2>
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
            hint={t("access.admin.company.supportPhoneHint")}
            required
          >
            <PhoneInput
              value={v.supportPhone}
              defaultCode={initial.phoneCountryCode}
              disabled={d}
              onChange={(supportPhone) => setV({ ...v, supportPhone })}
            />
          </Field>
        </div>
        {saveRow("support")}
      </form>

      <form {...formOf("address")}>
        <h2 className="adm-panel__title" id="company-address-title">
          {t("access.admin.company.addressTitle")}
        </h2>
        {!hadAddress ? <p className="adm-muted">{t("access.admin.company.addressHint")}</p> : null}
        <AddressForm
          value={addr}
          onChange={setAddr}
          errors={addrErrors}
          catalogue={catalogue}
          disabled={d}
          required={hadAddress || !isEmptyAddress(addr)}
        />
        {saveRow("address")}
      </form>

      <form {...formOf("region")}>
        <h2 className="adm-panel__title" id="company-region-title">
          {t("access.admin.company.regionTitle")}
        </h2>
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
        {saveRow("region")}
      </form>

      <form {...formOf("names")}>
        <h2 className="adm-panel__title" id="company-names-title">
          {t("access.admin.company.namesTitle")}
        </h2>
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
        {saveRow("names")}
      </form>

      <form {...formOf("signIn")}>
        <h2 className="adm-panel__title" id="company-signIn-title">
          {t("access.admin.company.signInTitle")}
        </h2>
        <div className="adm-grid">
          {/* Two-factor is set per role now (standard 6.1 §5.7, DL-3120). */}
          <p className="adm-note adm-grid__wide">{t("access.admin.company.twoFactorMoved")}</p>
          <Field label={t("access.admin.company.idle")} hint={t("access.admin.company.idleHint")}>
            <Input
              type="number"
              inputMode="numeric"
              min={Math.min(60, initial.idleSignOutMinutes)}
              max={43200}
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
        {saveRow("signIn")}
      </form>

      <form {...formOf("work")}>
        <h2 className="adm-panel__title" id="company-work-title">
          {t("access.admin.company.workTitle")}
        </h2>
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
        {saveRow("work")}
      </form>

      {canEdit ? null : <p className="adm-muted">{t("access.admin.company.ownerOnly")}</p>}
    </div>
  );
}
