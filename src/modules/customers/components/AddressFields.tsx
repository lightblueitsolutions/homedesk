"use client";

import { isMapLink } from "../lib/mapLink";
import { Input } from "@/core/ui";
import { Field } from "./Field";
import { useLabelled } from "./CustomersProvider";
import { Segmented } from "./Segmented";
import { ADDRESS_LABELS, type AddressInput, type AddressLabel } from "../types";

export const emptyAddress = (): AddressInput => ({
  label: "home",
  label_text: "",
  address_text: "",
  map_link: "",
  landmark: "",
  pin_code: "",
});

/** Address fields (Phase 1 section 6.3), with the training hint next to the map link. */
export function AddressFields({
  value,
  onChange,
  errors = {},
  hideMapLink = false,
}: {
  value: AddressInput;
  onChange: (v: AddressInput) => void;
  /** The jobs first entry asks for the map link in its own Location section (DL-321). */
  hideMapLink?: boolean;
  /** Language keys of field problems, from addressProblems(). */
  errors?: Partial<Record<keyof AddressInput, string>>;
}) {
  const t = useLabelled();
  const set = <K extends keyof AddressInput>(k: K, v: AddressInput[K]) =>
    onChange({ ...value, [k]: v });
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
        <Field
          label={t("customers.address.text")}
          required
          error={errors.address_text ? t(errors.address_text) : undefined}
        >
          <Input
            value={value.address_text}
            maxLength={500}
            onChange={(e) => set("address_text", e.target.value)}
          />
        </Field>
      </div>
      <Field
        label={t("customers.address.pin")}
        required
        error={errors.pin_code ? t(errors.pin_code) : undefined}
      >
        <Input
          value={value.pin_code}
          inputMode="numeric"
          maxLength={6}
          mono
          onChange={(e) => set("pin_code", e.target.value.replace(/\D/g, ""))}
        />
      </Field>
      <Field label={t("customers.address.landmark")}>
        <Input
          value={value.landmark ?? ""}
          maxLength={120}
          onChange={(e) => set("landmark", e.target.value)}
        />
      </Field>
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

/** Field problems as language keys, or an empty object when the address is fine. */
export function addressProblems(
  a: AddressInput,
  required: boolean,
): Partial<Record<keyof AddressInput, string>> {
  const p: Partial<Record<keyof AddressInput, string>> = {};
  const any = a.address_text.trim() || a.pin_code || a.map_link?.trim() || a.landmark?.trim();
  if (!required && !any) return p;
  if (!a.address_text.trim()) p.address_text = "customers.address.errors.text";
  if (!/^[1-9][0-9]{5}$/.test(a.pin_code)) p.pin_code = "customers.address.errors.pin";
  if (a.map_link?.trim() && !isMapLink(a.map_link.trim()))
    p.map_link = "customers.address.errors.link";
  return p;
}

export function cleanAddress(a: AddressInput): AddressInput {
  return {
    ...a,
    label_text: a.label === "other" ? a.label_text?.trim() || null : null,
    address_text: a.address_text.trim(),
    map_link: a.map_link?.trim() || null,
    landmark: a.landmark?.trim() || null,
  };
}
