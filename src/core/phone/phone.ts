// One shared phone helper for the whole product (standard 12.4 [NN], DL-2646).
//
// Every phone number is stored and sent as a +country number (E.164), for example +919847012345.
// The database refuses anything else (CHECK on every phone column). These helpers are pure, so the
// phone box, server actions and tests all use the same rules.
import { parsePhoneNumberFromString, getCountryCallingCode, getCountries } from "libphonenumber-js";
import type { CountryCode } from "libphonenumber-js";

/** The same rule as the database CHECK. */
export const E164_PATTERN = /^\+[1-9][0-9]{6,14}$/;

export function isE164(value: string | null | undefined): value is string {
  return typeof value === "string" && E164_PATTERN.test(value);
}

/** "+91", "91" or " +91 " to "+91"; "" when there are no digits. */
export function cleanCode(code: string | null | undefined): string {
  const digits = (code ?? "").replace(/\D/g, "");
  return digits ? `+${digits}` : "";
}

/**
 * Anything typed as a +country number. A number without + or 00 takes `defaultCode` (the
 * location's, else the company's country code). One leading trunk 0 of a national number is
 * dropped, except for Italy. Returns null when nothing was typed. The result may still be
 * incomplete: check it with isValidPhone.
 */
export function toE164(raw: string | null | undefined, defaultCode: string): string | null {
  const input = (raw ?? "").trim();
  let digits = input.replace(/\D/g, "");
  if (!digits) return null;
  if (input.startsWith("+")) return `+${digits}`;
  if (digits.startsWith("00")) return `+${digits.slice(2)}`;
  const cc = cleanCode(defaultCode).slice(1);
  if (!cc) return null;
  // Older Indian data sometimes had the country code without the + (12 digits starting 91).
  if (cc === "91" && digits.length === 12 && digits.startsWith("91")) return `+${digits}`;
  // Any other country: a number that already starts with its code (a spreadsheet dropped the +,
  // 971501234567) is kept as it is when that reading is a real number and the doubled one is not.
  if (digits.startsWith(cc) && digits.length > cc.length) {
    const asIs = parsePhoneNumberFromString(`+${digits}`);
    const doubled = parsePhoneNumberFromString(`+${cc}${digits}`);
    if (asIs?.isValid() && !doubled?.isValid()) return `+${digits}`;
  }
  if (cc !== "39" && digits.startsWith("0")) digits = digits.slice(1);
  if (!digits) return null;
  return `+${cc}${digits}`;
}

export type PhoneKind = "mobile" | "any";

/**
 * A complete, real-looking number: the database shape, the country's own number plan, and for a
 * mobile in India the 10-digit 6-9 rule the database also keeps (app.phone_is_valid).
 */
export function isValidPhone(
  value: string | null | undefined,
  kind: PhoneKind = "mobile",
): boolean {
  if (!isE164(value)) return false;
  if (kind === "mobile" && value.startsWith("+91") && !/^\+91[6-9][0-9]{9}$/.test(value))
    return false;
  const parsed = parsePhoneNumberFromString(value);
  return !!parsed && parsed.isValid();
}

/** The country calling code a +number starts with (calling codes never prefix one another). */
export function callingCodeOf(value: string | null | undefined): string {
  const digits = (value ?? "").replace(/\D/g, "");
  const known = new Set(phoneCountries().map((c) => c.code.slice(1)));
  for (let n = 1; n <= 3 && n <= digits.length; n++) {
    if (known.has(digits.slice(0, n))) return `+${digits.slice(0, n)}`;
  }
  return "";
}

/**
 * The country code and the national part of a stored number, for the phone box. `preferredCode`
 * is the code the person picked with "Change country": an unfinished number such as +447 cannot be
 * parsed yet, and must not fall back to the company's code while it is being typed.
 */
export function splitPhone(
  value: string | null | undefined,
  defaultCode: string,
  preferredCode?: string | null,
): { code: string; national: string } {
  const v = (value ?? "").trim();
  if (v.startsWith("+")) {
    const digits = v.replace(/\D/g, "");
    const preferred = cleanCode(preferredCode);
    if (preferred && digits.startsWith(preferred.slice(1))) {
      return { code: preferred, national: digits.slice(preferred.length - 1) };
    }
    const parsed = parsePhoneNumberFromString(v);
    if (parsed)
      return { code: `+${parsed.countryCallingCode}`, national: String(parsed.nationalNumber) };
    const code = callingCodeOf(v) || cleanCode(defaultCode);
    if (code && digits.startsWith(code.slice(1))) {
      return { code, national: digits.slice(code.length - 1) };
    }
    return { code, national: digits };
  }
  return { code: cleanCode(defaultCode), national: v.replace(/\D/g, "") };
}

/** Grouped for reading: +91 98470 12345. A value that is not a +country number is shown as given. */
export function formatPhone(value: string | null | undefined): string {
  if (!value) return "";
  if (value.startsWith("+")) {
    const parsed = parsePhoneNumberFromString(value);
    return parsed ? parsed.formatInternational() : value;
  }
  return value.length === 10 ? `${value.slice(0, 5)} ${value.slice(5)}` : value;
}

/** Last four digits only, for anything that could end up in a log. */
export function maskPhone(value: string | null | undefined): string {
  const digits = (value ?? "").replace(/\D/g, "");
  return digits ? `******${digits.slice(-4)}` : "";
}

/**
 * The tel: link. A stored +country number is used as it is; an older national value takes the
 * given code.
 */
export function telHref(value: string, countryCode = ""): string {
  const v = value.trim();
  if (v.startsWith("+")) return `tel:+${v.replace(/\D/g, "")}`;
  const e164 = toE164(v, countryCode);
  return `tel:${e164 ?? v.replace(/[^0-9+]/g, "")}`;
}

/** Digits with the country code and no +, as WhatsApp's wa.me links want them. */
export function whatsAppDigits(value: string | null | undefined, countryCode = ""): string | null {
  if (!value) return null;
  const e164 = value.trim().startsWith("+") ? value.trim() : toE164(value, countryCode);
  return e164 ? e164.replace(/\D/g, "") : null;
}

export interface PhoneCountry {
  /** ISO 3166-1 alpha-2, such as IN. */
  iso: string;
  /** Such as +91. */
  code: string;
}

let countriesCache: PhoneCountry[] | null = null;

/** Every country with its calling code, for "Change country". Names come from the browser. */
export function phoneCountries(): PhoneCountry[] {
  if (!countriesCache) {
    countriesCache = getCountries().map((iso: CountryCode) => ({
      iso,
      code: `+${getCountryCallingCode(iso)}`,
    }));
  }
  return countriesCache;
}
