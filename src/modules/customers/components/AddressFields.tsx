"use client";

import { isMapLink } from "../lib/mapLink";
import { Input } from "@/core/ui";
import { laterPart } from "@/core/ui/later";
import "@/core/address/address.css";
import {
  addressProblems as partsProblems,
  cleanAddress as cleanParts,
  isAddressProblem,
  type AddressCatalogue,
  type AddressDefaults,
  type AddressField,
  type AddressParts,
  type AddressProblem,
} from "@/core/address/model";
import { Field } from "./Field";
import { useLabelled } from "./CustomersProvider";
import { Segmented } from "./Segmented";
import { ADDRESS_LABELS, type AddressInput, type AddressLabel } from "../types";

// Comes after the page (DL-6240). It is drawn with it where the page starts with an address.
const AddressForm = laterPart(
  () => import("@/core/address/AddressForm").then((m) => m.AddressForm),
  true,
);

/** A new customer address, in the branch's or company's country and state (standard 12.5). */
export const emptyAddress = (d?: Partial<AddressDefaults>): AddressInput => ({
  label: "home",
  label_text: "",
  address_line1: "",
  address_line2: "",
  address_line3: "",
  city: "",
  state_code: d?.stateCode ?? "",
  country_code: d?.countryCode ?? "",
  map_link: "",
  landmark: "",
  pin_code: "",
});

/** The customer address's parts for the shared address form. */
export function toParts(a: AddressInput): AddressParts {
  return {
    line1: a.address_line1 ?? a.address_text ?? "",
    line2: a.address_line2 ?? "",
    line3: a.address_line3 ?? "",
    city: a.city ?? "",
    stateCode: a.state_code ?? "",
    countryCode: a.country_code ?? "",
    postalCode: a.pin_code ?? "",
  };
}

function withParts(a: AddressInput, p: AddressParts): AddressInput {
  return {
    ...a,
    address_line1: p.line1,
    address_line2: p.line2,
    address_line3: p.line3,
    city: p.city,
    state_code: p.stateCode,
    country_code: p.countryCode,
    pin_code: p.postalCode,
  };
}

/** Which customer-address key each shared-form field is stored under. */
const PART_KEY: Record<AddressField, keyof AddressInput> = {
  line1: "address_line1",
  line2: "address_line2",
  line3: "address_line3",
  city: "city",
  stateCode: "state_code",
  countryCode: "country_code",
  postalCode: "pin_code",
};

/**
 * Customer address (Phase 1 section 6.3): its label, the shared address form (standard 12.5),
 * landmark and the map link with the training hint.
 */
export function AddressFields({
  value,
  onChange,
  errors = {},
  hideMapLink = false,
  legacy = false,
}: {
  value: AddressInput;
  onChange: (v: AddressInput) => void;
  /** The jobs first entry asks for the map link in its own Location section (DL-321). */
  hideMapLink?: boolean;
  /** Field problems from addressProblems(): address problem keys, or language keys. */
  errors?: Partial<Record<keyof AddressInput, string>>;
  /** Saved before addresses had parts: say what to check. */
  legacy?: boolean;
}) {
  const t = useLabelled();
  const set = <K extends keyof AddressInput>(k: K, v: AddressInput[K]) =>
    onChange({ ...value, [k]: v });
  const partErrors: Partial<Record<AddressField, AddressProblem>> = {};
  for (const [field, key] of Object.entries(PART_KEY) as Array<
    [AddressField, keyof AddressInput]
  >) {
    const e = errors[key];
    if (isAddressProblem(e)) partErrors[field] = e;
  }
  return (
    <div className="cust-form-grid">
      <div className="cust-span-2">
        <Field label={t("customers.address.label")}>
          <Segmented<AddressLabel>
            label={t("customers.address.label")}
            value={value.label}
            onChange={(v) => set("label", v)}
            options={ADDRESS_LABELS.map((l) => ({
              value: l,
              label: t(`customers.address.labels.${l}`),
            }))}
          />
        </Field>
      </div>
      {value.label === "other" ? (
        <div className="cust-span-2">
          <Field label={t("customers.address.labelText")}>
            <Input
              value={value.label_text ?? ""}
              maxLength={40}
              onChange={(e) => set("label_text", e.target.value)}
            />
          </Field>
        </div>
      ) : null}
      <div className="cust-span-2">
        <AddressForm
          value={toParts(value)}
          onChange={(p) => onChange(withParts(value, p))}
          errors={partErrors}
          legacy={legacy}
        />
      </div>
      <div className="cust-span-2">
        <Field label={t("customers.address.landmark")}>
          <Input
            value={value.landmark ?? ""}
            maxLength={120}
            onChange={(e) => set("landmark", e.target.value)}
          />
        </Field>
      </div>
      {hideMapLink ? null : (
        <div className="cust-span-2">
          <Field
            label={t("customers.address.mapLink")}
            hint={t("customers.address.mapLinkHint")}
            error={errors.map_link ? t(errors.map_link) : undefined}
          >
            <Input
              value={value.map_link ?? ""}
              type="url"
              inputMode="url"
              onChange={(e) => set("map_link", e.target.value)}
            />
          </Field>
        </div>
      )}
    </div>
  );
}

/**
 * Field problems, or an empty object when the address is fine: the shared address rule's keys for
 * the parts (standard 12.5), a language key for the map link.
 */
export function addressProblems(
  a: AddressInput,
  required: boolean,
  catalogue: AddressCatalogue,
): Partial<Record<keyof AddressInput, string>> {
  const p: Partial<Record<keyof AddressInput, string>> = {};
  const parts = toParts(a);
  const any =
    parts.line1.trim() ||
    parts.line2.trim() ||
    parts.city.trim() ||
    parts.postalCode.trim() ||
    a.map_link?.trim() ||
    a.landmark?.trim();
  if (!required && !any) return p;
  for (const [field, problem] of Object.entries(partsProblems(parts, catalogue)) as Array<
    [AddressField, AddressProblem]
  >) {
    p[PART_KEY[field]] = problem;
  }
  if (a.map_link?.trim() && !isMapLink(a.map_link.trim()))
    p.map_link = "customers.address.errors.link";
  return p;
}

/** Trimmed, ready to send: the parts only (the database writes the one line from them). */
export function cleanAddress(a: AddressInput, catalogue: AddressCatalogue): AddressInput {
  const parts = cleanParts(toParts(a), catalogue);
  return {
    label: a.label,
    label_text: a.label === "other" ? a.label_text?.trim() || null : null,
    address_line1: parts.line1,
    address_line2: parts.line2 || null,
    address_line3: parts.line3 || null,
    city: parts.city,
    state_code: parts.stateCode || null,
    country_code: parts.countryCode,
    pin_code: parts.postalCode,
    map_link: a.map_link?.trim() || null,
    landmark: a.landmark?.trim() || null,
    ...(a.is_default !== undefined ? { is_default: a.is_default } : {}),
  };
}

/** True when nothing but the label was typed (country and state defaults do not count). */
export function isBlankAddress(a: AddressInput): boolean {
  const p = toParts(a);
  return !(p.line1.trim() || p.line2.trim() || p.city.trim() || p.postalCode.trim());
}
