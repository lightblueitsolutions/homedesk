// The number plans of all countries (28 KB when it travels). Only library.ts and, later than the page
// itself, library.browser.ts read it.
import { getCountries, getCountryCallingCode, parsePhoneNumberFromString } from "libphonenumber-js";

export const full = {
  /** A real number of its country's plan. */
  isReal: (value: string): boolean => parsePhoneNumberFromString(value)?.isValid() ?? false,
  countries: (): { iso: string; code: string }[] =>
    getCountries().map((iso) => ({ iso, code: `+${getCountryCallingCode(iso)}` })),
};
export type PhoneLibrary = typeof full;
