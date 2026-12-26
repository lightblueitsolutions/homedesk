"use client";

import { useState, type FormEvent } from "react";
import { ActionButton, Button, Field, Input, Select, Toggle } from "@/core/ui";
import { t } from "@/core/i18n";
import { whatsAppDigits } from "@/core/phone";
import { PhoneInput } from "@/core/phone/PhoneInput";
import { errorKey, postJson } from "@/modules/access/ui/post";
import { AddressForm } from "@/core/address/AddressForm";
import {
  addressProblems,
  cleanAddress,
  emptyAddress,
  isAddressProblem,
  PROBLEM_FIELD,
  withCountry,
  type AddressCatalogue,
  type AddressField,
  type AddressParts,
  type AddressProblem,
} from "@/core/address/model";
import { COUNTRIES, onboardProblems, type CountryCode, type OnboardForm } from "../model";
import "./platform-console.css";

interface PlanOption {
  planKey: string;
  name: string;
  branchesIncluded: number | null;
}

interface Made {
  link: string | null;
  company: string;
  ownerName: string;
  ownerMobile: string;
  ownerEmail: string;
  phoneCode: string;
  tenantId: string;
}

const newKey = () => crypto.randomUUID();

/** The one-time link, shown once, with WhatsApp and email buttons (section 4.2). */
function Result({ made }: { made: Made }) {
  const [copied, setCopied] = useState(false);
  if (!made.link) {
    return (
      <div className="pc-link-box" role="status">
        <span>{t("platform.onboard.repeat")}</span>
        <a className="platform-back" href={`/platform/tenants/${made.tenantId}`}>
          {t("platform.onboard.openCompany")}
        </a>
      </div>
    );
  }
  const text = t("platform.onboard.message", {
    name: made.ownerName,
    company: made.company,
    link: made.link,
  });
  const wa = `https://wa.me/${whatsAppDigits(made.ownerMobile, made.phoneCode) ?? ""}?text=${encodeURIComponent(text)}`;
  const mail = `mailto:${encodeURIComponent(made.ownerEmail)}?subject=${encodeURIComponent(
    t("platform.onboard.mailSubject", { company: made.company }),
  )}&body=${encodeURIComponent(text)}`;
  return (
    <div className="pc-link-box" role="status">
      <span>{t("platform.onboard.done", { company: made.company })}</span>
      <span>{made.link}</span>
      <p className="pc-muted">{t("platform.onboard.linkHint")}</p>
      <div className="pc-actions">
        <a className="platform-back" href={wa} target="_blank" rel="noopener noreferrer">
          {t("platform.onboard.sendWhatsApp")}
        </a>
        <a className="platform-back" href={mail}>
          {t("platform.onboard.sendEmail")}
        </a>
        <Button
          type="button"
          variant="secondary"
          size="sm"
          onClick={() => {
            void navigator.clipboard?.writeText(made.link ?? "").then(() => setCopied(true));
          }}
        >
          {copied ? t("platform.users.copied") : t("platform.users.copy")}
        </Button>
        <a className="platform-back" href={`/platform/tenants/${made.tenantId}`}>
          {t("platform.onboard.openCompany")}
        </a>
      </div>
    </div>
  );
}

export function OnboardScreen({
  plans,
  catalogue,
}: {
  plans: PlanOption[];
  /** Countries and states for the first location's address (standard 12.5). */
  catalogue: AddressCatalogue;
}) {
  const firstPlan = plans.find((p) => p.planKey === "core") ?? plans[0];
  const [f, setF] = useState<OnboardForm>({
    legalName: "",
    displayName: "",
    country: "IN",
    currency: "INR",
    timeZone: "Asia/Kolkata",
    planKey: firstPlan?.planKey ?? "",
    billingCycle: "monthly",
    allowedBranches: String(firstPlan?.branchesIncluded ?? 1),
    paidUntil: "",
    ownerName: "",
    ownerMobile: "",
    ownerEmail: "",
    appointments: false,
    locationName: "",
    locationPhone: "",
    locationEmail: "",
  });
  const [addr, setAddr] = useState<AddressParts>(() => emptyAddress({ countryCode: "IN" }));
  const [addrErrors, setAddrErrors] = useState<Partial<Record<AddressField, AddressProblem>>>({});
  const [key, setKey] = useState(newKey);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const [made, setMade] = useState<Made | null>(null);
  const country = COUNTRIES.find((c) => c.code === f.country) ?? COUNTRIES[0];
  // The first location is in the company's country: its address form offers only that country.
  const placeCatalogue: AddressCatalogue = {
    countries: catalogue.countries.filter((c) => c.code === f.country),
    states: catalogue.states.filter((s) => s.countryCode === f.country),
  };

  function setCountry(code: CountryCode) {
    const c = COUNTRIES.find((x) => x.code === code) ?? COUNTRIES[0];
    setF({ ...f, country: c.code, currency: c.currency, timeZone: c.timeZone });
    setAddr((a) => withCountry(a, c.code, catalogue));
    setAddrErrors({});
  }
  function setPlan(planKey: string) {
    const p = plans.find((x) => x.planKey === planKey);
    setF({ ...f, planKey, allowedBranches: String(p?.branchesIncluded ?? f.allowedBranches) });
  }

  async function submit(e: FormEvent) {
    e.preventDefault();
    const problems = onboardProblems(f);
    if (problems.length) return setError(t(`platform.onboard.errors.${problems[0]}`));
    // The first location's address: the company's country, the one address rule (DL-3342).
    const where = { ...addr, countryCode: f.country };
    const addrProblems = addressProblems(where, catalogue);
    setAddrErrors(addrProblems);
    if (Object.keys(addrProblems).length)
      return setError(t("platform.onboard.errors.location_address"));
    const place = cleanAddress(where, catalogue);
    setBusy(true);
    setError(null);
    const res = await postJson("/api/platform/onboard", {
      values: {
        request_key: key,
        legal_name: f.legalName.trim(),
        display_name: f.displayName.trim() || f.legalName.trim(),
        currency_code: f.currency,
        time_zone: f.timeZone.trim(),
        phone_country_code: country.phone,
        plan_key: f.planKey,
        billing_cycle: f.billingCycle,
        allowed_branches: Number(f.allowedBranches),
        paid_until: f.paidUntil,
        owner_name: f.ownerName.trim(),
        owner_mobile: f.ownerMobile,
        owner_email: f.ownerEmail.trim(),
        appointments: f.appointments,
        country_code: f.country,
        location_name: f.locationName.trim(),
        location_address_line1: place.line1,
        location_address_line2: place.line2,
        location_address_line3: place.line3,
        location_city: place.city,
        location_state: place.stateCode,
        location_postal_code: place.postalCode,
        location_phone: f.locationPhone,
        location_email: f.locationEmail.trim(),
      },
    });
    setBusy(false);
    if (!res.ok) {
      const problem = res.data.problem;
      if (isAddressProblem(problem)) setAddrErrors({ [PROBLEM_FIELD[problem]]: problem });
      return setError(t(`platform.onboard.errors.${errorKey(res.data)}`));
    }
    setMade({
      link: typeof res.data.link === "string" ? res.data.link : null,
      company: String(res.data.company ?? f.displayName ?? f.legalName),
      ownerName: String(res.data.owner_name ?? f.ownerName),
      ownerMobile: String(res.data.owner_mobile ?? ""),
      ownerEmail: String(res.data.owner_email ?? f.ownerEmail),
      phoneCode: String(res.data.phone_country_code ?? country.phone),
      tenantId: String(res.data.tenant_id ?? ""),
    });
    setKey(newKey());
  }

  if (made) return <Result made={made} />;

  const text = (
    k: keyof OnboardForm,
    label: string,
    opts: { hint?: string; max?: number; type?: string; mode?: "numeric" | "tel" | "email" } = {},
  ) => (
    <Field label={label} hint={opts.hint} id={`ob-${k}`}>
      <Input
        id={`ob-${k}`}
        type={opts.type ?? "text"}
        inputMode={opts.mode}
        value={String(f[k])}
        maxLength={opts.max ?? 160}
        onChange={(e) => setF({ ...f, [k]: e.target.value })}
      />
    </Field>
  );

  return (
    <form
      className="platform-form pc-card"
      onSubmit={submit}
      noValidate
      aria-label={t("platform.onboard.title")}
    >
      <h2 className="platform-h2 platform-form__wide">{t("platform.onboard.company")}</h2>
      {text("legalName", t("platform.onboard.legalName"), { max: 120 })}
      {text("displayName", t("platform.onboard.displayName"), {
        hint: t("platform.onboard.displayNameHint"),
        max: 120,
      })}
      <Field label={t("platform.onboard.country")} id="ob-country">
        <Select
          id="ob-country"
          value={f.country}
          onChange={(e) => setCountry(e.target.value as CountryCode)}
          options={COUNTRIES.map((c) => ({
            value: c.code,
            label: t(`platform.onboard.countries.${c.code}`),
          }))}
        />
      </Field>
      {text("currency", t("platform.tenant.currency"), {
        hint: t("platform.tenant.currencyHint"),
        max: 3,
      })}
      {text("timeZone", t("platform.tenant.timeZone"), {
        hint: t("platform.tenant.timeZoneHint"),
        max: 64,
      })}

      <h2 className="platform-h2 platform-form__wide">{t("platform.onboard.subscription")}</h2>
      <Field label={t("platform.tenants.plan")} id="ob-plan">
        <Select
          id="ob-plan"
          value={f.planKey}
          onChange={(e) => setPlan(e.target.value)}
          options={plans.map((p) => ({ value: p.planKey, label: p.name }))}
        />
      </Field>
      <Field label={t("platform.tenant.cycle")} id="ob-cycle">
        <Select
          id="ob-cycle"
          value={f.billingCycle}
          onChange={(e) => setF({ ...f, billingCycle: e.target.value as "monthly" | "yearly" })}
          options={(["monthly", "yearly"] as const).map((c) => ({
            value: c,
            label: t(`platform.cycle.${c}`),
          }))}
        />
      </Field>
      {text("allowedBranches", t("platform.tenant.allowedBranches"), { max: 4, mode: "numeric" })}
      {text("paidUntil", t("platform.tenants.paidUntil"), { type: "date", max: 10 })}
      <div className="platform-form__wide">
        <Toggle
          label={t("platform.tenant.appointments")}
          hint={t("platform.controls.appointmentsHint")}
          checked={f.appointments}
          onChange={(on) => setF({ ...f, appointments: on })}
        />
      </div>

      <h2 className="platform-h2 platform-form__wide">{t("platform.onboard.owner")}</h2>
      {text("ownerName", t("platform.onboard.ownerName"), { max: 120 })}
      <Field
        label={t("platform.onboard.ownerMobile")}
        hint={t("platform.onboard.ownerMobileHint")}
        id="ob-ownerMobile"
      >
        <PhoneInput
          id="ob-ownerMobile"
          value={f.ownerMobile}
          defaultCode={country.phone}
          onChange={(ownerMobile) => setF({ ...f, ownerMobile })}
        />
      </Field>
      {text("ownerEmail", t("platform.onboard.ownerEmail"), {
        max: 254,
        type: "email",
        mode: "email",
      })}

      <h2 className="platform-h2 platform-form__wide">{t("platform.onboard.location")}</h2>
      <p className="pc-muted platform-form__wide">{t("platform.onboard.locationIntro")}</p>
      {text("locationName", t("platform.onboard.locationName"), {
        hint: t("platform.onboard.locationNameHint"),
        max: 80,
      })}
      <Field
        label={t("platform.onboard.locationPhone")}
        hint={t("platform.onboard.locationPhoneHint")}
        id="ob-locationPhone"
      >
        <PhoneInput
          id="ob-locationPhone"
          value={f.locationPhone}
          defaultCode={country.phone}
          onChange={(locationPhone) => setF({ ...f, locationPhone })}
        />
      </Field>
      {text("locationEmail", t("platform.onboard.locationEmail"), {
        hint: t("platform.onboard.locationEmailHint"),
        max: 254,
        type: "email",
        mode: "email",
      })}
      <div className="platform-form__wide">
        <AddressForm
          value={{ ...addr, countryCode: f.country }}
          onChange={(a) => setAddr({ ...a, countryCode: f.country })}
          errors={addrErrors}
          catalogue={placeCatalogue}
        />
      </div>

      {error ? (
        <p className="pc-error platform-form__wide" role="alert">
          {error}
        </p>
      ) : null}
      <div className="platform-form__actions platform-form__wide">
        <ActionButton busy={busy} doneLabel={false} type="submit" variant="primary">
          {t("platform.onboard.submit")}
        </ActionButton>
      </div>
    </form>
  );
}
