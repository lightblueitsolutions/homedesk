// Customer phone helpers now delegate to the one shared phone helper (standard 12.4, DL-2646):
// numbers are +country numbers, "+91 98470 12345", "098470 12345" and "9847012345" are one number.
import {
  formatPhone as coreFormat,
  isValidPhone,
  maskPhone as coreMask,
  toE164,
} from "@/core/phone";

/** Any typed form as a +country number; the company's code when none was typed. Null when empty. */
export function normalisePhone(raw: string | null | undefined, countryCode = "+91"): string | null {
  return toE164(raw, countryCode);
}

/** A complete mobile number (the country's number plan; India keeps its 10-digit 6-9 rule). */
export function isCompleteMobile(value: string | null, _countryCode = "+91"): boolean {
  void _countryCode;
  return isValidPhone(value, "mobile");
}

/** Last four digits only, for anything that could end up in a log. */
export function maskPhone(value: string | null | undefined): string {
  return coreMask(value);
}

/** Grouped for reading: +91 98470 12345. */
export function formatPhone(value: string | null | undefined): string {
  return coreFormat(value);
}
