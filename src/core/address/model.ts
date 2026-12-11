// Standard v4.1 §12.5: one address shape and one set of rules for every address in HomeDesk
// (company, branch, customer, any person or counterparty). The database applies the same rules
// (app.address_problem); this copy lets the form say what is wrong before saving.
// Framework-free so it can be tested without a browser.

import type { PostalLabel, RegionCountry, RegionState } from "@/core/regional/formats";

export interface AddressParts {
  line1: string;
  line2: string;
  line3: string;
  city: string;
  /** ISO 3166-2 code when the country has a list, else the typed state or region. */
  stateCode: string;
  /** ISO 3166-1 alpha-2. */
  countryCode: string;
  postalCode: string;
}

export type AddressField = keyof AddressParts;

/** Problem keys, the same as the database's (hint of the refusal). */
export const ADDRESS_PROBLEMS = [
  "address_line1_invalid",
  "address_line_invalid",
  "address_city_invalid",
  "address_country_invalid",
  "address_state_invalid",
  "address_postal_invalid",
] as const;
export type AddressProblem = (typeof ADDRESS_PROBLEMS)[number];
export const isAddressProblem = (v: unknown): v is AddressProblem =>
  typeof v === "string" && (ADDRESS_PROBLEMS as readonly string[]).includes(v);

/** Which field each problem belongs to. */
export const PROBLEM_FIELD: Record<AddressProblem, AddressField> = {
  address_line1_invalid: "line1",
  address_line_invalid: "line2",
  address_city_invalid: "city",
  address_country_invalid: "countryCode",
  address_state_invalid: "stateCode",
  address_postal_invalid: "postalCode",
};

export interface AddressCatalogue {
  countries: RegionCountry[];
  states: RegionState[];
}

/** The defaults a new address starts from: the branch's override, else the company's (§12.5). */
export interface AddressDefaults {
  countryCode: string;
  stateCode: string;
}

export const LINE_MAX = 120;
export const CITY_MAX = 80;

export function emptyAddress(d?: Partial<AddressDefaults>): AddressParts {
  return {
    line1: "",
    line2: "",
    line3: "",
    city: "",
    stateCode: d?.stateCode ?? "",
    countryCode: d?.countryCode ?? "",
    postalCode: "",
  };
}

export function statesOf(cat: AddressCatalogue, countryCode: string): RegionState[] {
  return cat.states.filter((s) => s.countryCode === countryCode);
}

export function countryOf(cat: AddressCatalogue, countryCode: string): RegionCountry | undefined {
  return cat.countries.find((c) => c.code === countryCode);
}

/** The language key of the postal code's name in this country ("PIN code", "ZIP code", ...). */
export function postalLabelKey(country: RegionCountry | undefined): string {
  const label: PostalLabel = country?.postalLabel ?? "postal_code";
  return `core.address.postal.${label}`;
}

/** The country uses postal codes (unknown country: yes, so the field is offered). */
export function usesPostal(country: RegionCountry | undefined): boolean {
  return country ? country.postalPattern !== null : true;
}

/**
 * Postal code as stored: trimmed, upper case, single spaces. Where the country's form has no
 * space (PIN code, ZIP code), spaces are taken out. Same as app.address_postal_normal.
 */
export function normalisePostal(value: string, country?: RegionCountry): string {
  const v = value.trim();
  if (!v) return "";
  if (country?.postalPattern && !country.postalPattern.includes(" ")) {
    return v.replace(/\s+/g, "").toUpperCase();
  }
  return v.replace(/\s+/g, " ").toUpperCase();
}

/**
 * The address's problems, by field, as problem keys. An address that is not required and left
 * empty has none. Same rules as app.address_problem.
 */
export function addressProblems(
  a: AddressParts,
  cat: AddressCatalogue,
  required = true,
): Partial<Record<AddressField, AddressProblem>> {
  const p: Partial<Record<AddressField, AddressProblem>> = {};
  if (!required && isEmptyAddress(a)) return p;
  const line1 = a.line1.trim();
  if (!line1 || line1.length > LINE_MAX) p.line1 = "address_line1_invalid";
  if (a.line2.trim().length > LINE_MAX) p.line2 = "address_line_invalid";
  if (a.line3.trim().length > LINE_MAX) p.line3 = "address_line_invalid";
  const city = a.city.trim();
  if (!city || city.length > CITY_MAX) p.city = "address_city_invalid";
  const country = countryOf(cat, a.countryCode);
  if (!country) {
    p.countryCode = "address_country_invalid";
    return p;
  }
  const state = a.stateCode.trim();
  const list = statesOf(cat, country.code);
  if (!state) {
    if (country.hasStates) p.stateCode = "address_state_invalid";
  } else if (
    state.length < 2 ||
    state.length > 80 ||
    (list.length > 0 && !list.some((s) => s.code === state))
  ) {
    p.stateCode = "address_state_invalid";
  }
  const postal = normalisePostal(a.postalCode, country);
  if (country.postalPattern === null) {
    if (postal) p.postalCode = "address_postal_invalid";
  } else if (
    country.postalPattern &&
    (!postal || !new RegExp(country.postalPattern).test(postal))
  ) {
    p.postalCode = "address_postal_invalid";
  }
  return p;
}

/** Nothing typed (the defaults for country and state do not count). */
export function isEmptyAddress(a: AddressParts): boolean {
  return !(
    a.line1.trim() ||
    a.line2.trim() ||
    a.line3.trim() ||
    a.city.trim() ||
    a.postalCode.trim()
  );
}

/** Trimmed parts ready to send; empty optional parts become "". */
export function cleanAddress(a: AddressParts, cat: AddressCatalogue): AddressParts {
  const country = countryOf(cat, a.countryCode);
  return {
    line1: a.line1.trim(),
    line2: a.line2.trim(),
    line3: a.line3.trim(),
    city: a.city.trim(),
    stateCode: a.stateCode.trim(),
    countryCode: a.countryCode.trim().toUpperCase(),
    postalCode: usesPostal(country) ? normalisePostal(a.postalCode, country) : "",
  };
}

/** Country changed: the state list is the new country's, so the old state is cleared (§12.5). */
export function withCountry(
  a: AddressParts,
  countryCode: string,
  cat: AddressCatalogue,
): AddressParts {
  if (countryCode === a.countryCode) return a;
  const country = countryOf(cat, countryCode);
  return {
    ...a,
    countryCode,
    stateCode: "",
    postalCode: usesPostal(country) ? a.postalCode : "",
  };
}

/** The state as people read it: the list name, else the typed text. */
export function stateLabel(cat: AddressCatalogue, countryCode: string, stateCode: string): string {
  return (
    cat.states.find((s) => s.countryCode === countryCode && s.code === stateCode)?.name ?? stateCode
  );
}

/** One line, as the database writes it (app.address_compose): lines, city, state. */
export function composeAddress(a: AddressParts, cat: AddressCatalogue): string {
  return [a.line1, a.line2, a.line3, a.city, stateLabel(cat, a.countryCode, a.stateCode)]
    .map((x) => x.trim())
    .filter(Boolean)
    .join(", ");
}

/** The parts in the database's column names (branches, customer_addresses). */
export function toColumns(a: AddressParts): {
  address_line1: string;
  address_line2: string | null;
  address_line3: string | null;
  city: string;
  state_code: string | null;
  country_code: string;
  pin_code: string | null;
} {
  return {
    address_line1: a.line1,
    address_line2: a.line2 || null,
    address_line3: a.line3 || null,
    city: a.city,
    state_code: a.stateCode || null,
    country_code: a.countryCode,
    pin_code: a.postalCode || null,
  };
}

/** A saved row back into parts. Older rows have the whole old address as line 1 and no city. */
export function fromColumns(r: {
  address_line1?: string | null;
  address_text?: string | null;
  address?: string | null;
  address_line2?: string | null;
  address_line3?: string | null;
  city?: string | null;
  state_code?: string | null;
  country_code?: string | null;
  pin_code?: string | null;
}): AddressParts {
  return {
    line1: r.address_line1 ?? r.address_text ?? r.address ?? "",
    line2: r.address_line2 ?? "",
    line3: r.address_line3 ?? "",
    city: r.city ?? "",
    stateCode: r.state_code ?? "",
    countryCode: r.country_code ?? "",
    postalCode: r.pin_code ?? "",
  };
}
