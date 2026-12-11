"use client";

import { createContext, useContext, useId, useMemo, useState, type ReactNode } from "react";
import { Button, Field, Input, Select } from "@/core/ui";
import { t } from "@/core/i18n";
import {
  countryOf,
  postalLabelKey,
  statesOf,
  usesPostal,
  withCountry,
  type AddressCatalogue,
  type AddressDefaults,
  type AddressField,
  type AddressParts,
  type AddressProblem,
  CITY_MAX,
  LINE_MAX,
} from "./model";
import "./address.css";

/**
 * THE address form (standard v4.1 §12.5), used for every address in HomeDesk: company, branch,
 * customer, any person or counterparty. Line 1, line 2, line 3 behind "Add line", city, state
 * (a list where the country has one, else text), country and the postal code under the country's
 * own name (PIN code, ZIP code, Postcode). Changing the country clears the state and loads the new
 * country's list.
 *
 * The country and state lists and the defaults come from <AddressSetupProvider>, placed once by the
 * page (server: getAddressSetup). A form can also be given them directly.
 */

interface AddressSetup {
  catalogue: AddressCatalogue;
  defaults: AddressDefaults;
}

const AddressSetupCtx = createContext<AddressSetup | null>(null);

export function AddressSetupProvider({
  catalogue,
  defaults,
  children,
}: AddressSetup & { children: ReactNode }) {
  const value = useMemo(() => ({ catalogue, defaults }), [catalogue, defaults]);
  return <AddressSetupCtx.Provider value={value}>{children}</AddressSetupCtx.Provider>;
}

const EMPTY_SETUP: AddressSetup = {
  catalogue: { countries: [], states: [] },
  defaults: { countryCode: "", stateCode: "" },
};

/** The lists and defaults of the page, or empty lists when none was given. */
export function useAddressSetup(): AddressSetup {
  return useContext(AddressSetupCtx) ?? EMPTY_SETUP;
}

/** The message for a problem key, with the country's postal word and example where it fits. */
export function addressProblemText(
  problem: AddressProblem,
  catalogue: AddressCatalogue,
  countryCode: string,
): string {
  if (problem !== "address_postal_invalid") return t(`core.address.errors.${problem}`);
  const c = countryOf(catalogue, countryCode);
  const label = t(postalLabelKey(c));
  return c?.postalExample
    ? t("core.address.errors.address_postal_invalid", { label, example: c.postalExample })
    : t("core.address.errors.address_postal_invalid_plain", { label });
}

export function AddressForm({
  value,
  onChange,
  errors = {},
  disabled = false,
  required = true,
  catalogue: given,
  legacy = false,
}: {
  value: AddressParts;
  onChange: (v: AddressParts) => void;
  /** Problems by field, from addressProblems() or the database's refusal. */
  errors?: Partial<Record<AddressField, AddressProblem>>;
  disabled?: boolean;
  /** Mark line 1, city and country as required (an optional address may be left empty). */
  required?: boolean;
  /** Lists given directly instead of through AddressSetupProvider. */
  catalogue?: AddressCatalogue;
  /** The address was saved before it had separate parts: say what to check. */
  legacy?: boolean;
}) {
  const setup = useAddressSetup();
  const cat = given ?? setup.catalogue;
  const uid = useId();
  const [showLine3, setShowLine3] = useState(() => value.line3.trim() !== "");
  const country = countryOf(cat, value.countryCode);
  const stateList = statesOf(cat, value.countryCode);
  const stateRequired = required && country?.hasStates === true;
  const postal = usesPostal(country);

  const countryOptions = useMemo(() => {
    const list = cat.countries
      .map((c) => ({ value: c.code, label: c.name }))
      .sort((a, b) => a.label.localeCompare(b.label, "en"));
    // A saved country that is no longer on the list still shows.
    if (value.countryCode && !list.some((o) => o.value === value.countryCode)) {
      list.unshift({ value: value.countryCode, label: value.countryCode });
    }
    return [{ value: "", label: t("core.address.countryChoose") }, ...list];
  }, [cat.countries, value.countryCode]);

  const set = <K extends AddressField>(k: K, v: AddressParts[K]) => onChange({ ...value, [k]: v });
  const err = (f: AddressField) =>
    errors[f] ? addressProblemText(errors[f]!, cat, value.countryCode) : undefined;

  return (
    <div className="addr-grid" data-testid="address-form">
      {legacy ? <p className="addr-note addr-span-2">{t("core.address.oldAddressHint")}</p> : null}
      <div className="addr-span-2">
        <Field
          id={`${uid}-l1`}
          label={t("core.address.line1")}
          required={required}
          error={err("line1")}
        >
          <Input
            id={`${uid}-l1`}
            value={value.line1}
            maxLength={legacy ? 500 : LINE_MAX}
            autoComplete="address-line1"
            disabled={disabled}
            onChange={(e) => set("line1", e.target.value)}
          />
        </Field>
      </div>
      <div className="addr-span-2">
        <Field id={`${uid}-l2`} label={t("core.address.line2")} error={err("line2")}>
          <Input
            id={`${uid}-l2`}
            value={value.line2}
            maxLength={LINE_MAX}
            autoComplete="address-line2"
            disabled={disabled}
            onChange={(e) => set("line2", e.target.value)}
          />
        </Field>
      </div>
      {showLine3 ? (
        <div className="addr-span-2 addr-line3">
          <Field id={`${uid}-l3`} label={t("core.address.line3")} error={err("line3")}>
            <Input
              id={`${uid}-l3`}
              value={value.line3}
              maxLength={LINE_MAX}
              autoComplete="address-line3"
              disabled={disabled}
              onChange={(e) => set("line3", e.target.value)}
            />
          </Field>
          {!disabled ? (
            <Button
              variant="ghost"
              size="sm"
              type="button"
              onClick={() => {
                setShowLine3(false);
                set("line3", "");
              }}
            >
              {t("core.address.removeLine")}
            </Button>
          ) : null}
        </div>
      ) : !disabled ? (
        <div className="addr-span-2">
          <Button variant="ghost" size="sm" type="button" onClick={() => setShowLine3(true)}>
            {t("core.address.addLine")}
          </Button>
        </div>
      ) : null}
      <Field
        id={`${uid}-city`}
        label={t("core.address.city")}
        required={required}
        error={err("city")}
      >
        <Input
          id={`${uid}-city`}
          value={value.city}
          maxLength={CITY_MAX}
          autoComplete="address-level2"
          disabled={disabled}
          onChange={(e) => set("city", e.target.value)}
        />
      </Field>
      {stateList.length ? (
        <Field
          id={`${uid}-state`}
          label={t("core.address.state")}
          required={stateRequired}
          error={err("stateCode")}
        >
          <Select
            id={`${uid}-state`}
            value={value.stateCode}
            disabled={disabled}
            autoComplete="address-level1"
            onChange={(e) => set("stateCode", e.target.value)}
            options={[
              { value: "", label: t("core.address.stateChoose") },
              ...stateList.map((s) => ({ value: s.code, label: s.name })),
            ]}
          />
        </Field>
      ) : (
        <Field
          id={`${uid}-state`}
          label={t("core.address.state")}
          required={stateRequired}
          error={err("stateCode")}
        >
          <Input
            id={`${uid}-state`}
            value={value.stateCode}
            maxLength={80}
            autoComplete="address-level1"
            disabled={disabled}
            onChange={(e) => set("stateCode", e.target.value)}
          />
        </Field>
      )}
      <Field
        id={`${uid}-country`}
        label={t("core.address.country")}
        required={required}
        error={err("countryCode")}
      >
        <Select
          id={`${uid}-country`}
          value={value.countryCode}
          disabled={disabled}
          autoComplete="country"
          onChange={(e) => onChange(withCountry(value, e.target.value, cat))}
          options={countryOptions}
        />
      </Field>
      {postal ? (
        <Field
          id={`${uid}-postal`}
          label={t(postalLabelKey(country))}
          required={required && !!country?.postalPattern}
          error={err("postalCode")}
          hint={
            country?.postalExample
              ? t("core.address.postalHint", { example: country.postalExample })
              : undefined
          }
        >
          <Input
            id={`${uid}-postal`}
            value={value.postalCode}
            maxLength={10}
            mono
            autoComplete="postal-code"
            placeholder={country?.postalExample ?? undefined}
            disabled={disabled}
            onChange={(e) => set("postalCode", e.target.value.toUpperCase())}
          />
        </Field>
      ) : (
        <p className="addr-note">{t("core.address.noPostal")}</p>
      )}
    </div>
  );
}
