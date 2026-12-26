// Phone masking on screen (standard 6.1 section 12.6, Ibrahim's answer 8).
//
// A company setting: when its Owner switches "Hide phone numbers on screen" on, numbers on staff
// screens show only their last four digits ("•••• 2345"). Tapping to call still dials the full
// number (the tel: link keeps it). Works like the company's words (src/core/i18n/words.ts): the staff
// layout's PhoneMaskProvider sets it for every client component under it, in the browser and while
// the server draws them.
import * as React from "react";
import { formatPhone } from "./phone";

const createContext = (React as unknown as Record<string, unknown>)["createContext"] as
  (<T>(value: T) => React.Context<T>) | undefined;

/** Given by PhoneMaskProvider to the client components under it. */
export const PhoneMaskContext =
  typeof createContext === "function" ? createContext<boolean>(false) : null;

let browserMask = false;

/** Browser only: called by PhoneMaskProvider before its children render. */
export function setBrowserPhoneMask(on: boolean): void {
  if (typeof window !== "undefined") browserMask = on;
}

/** Whether the company hides phone numbers on screen right now. */
export function isPhoneMaskOn(): boolean {
  if (typeof window !== "undefined") return browserMask;
  if (!PhoneMaskContext) return false;
  try {
    // eslint-disable-next-line react-hooks/rules-of-hooks
    return React.use(PhoneMaskContext);
  } catch {
    return false;
  }
}

/** The last four digits only, for reading on screen: "•••• 2345". Empty stays empty. */
export function maskForScreen(value: string | null | undefined): string {
  const digits = (value ?? "").replace(/\D/g, "");
  if (!digits) return "";
  return `•••• ${digits.slice(-4)}`;
}

/**
 * A phone number as a staff screen shows it: grouped for reading (+91 98470 12345), or only the last
 * four digits when the company hides numbers. Use it for SHOWING a number only; a form's value, a
 * tel: link and anything sent to the server keep the full number. Client components only: a server
 * page has no company setting here and would always give the full number.
 */
export function displayPhone(value: string | null | undefined): string {
  return isPhoneMaskOn() ? maskForScreen(value) : formatPhone(value);
}

/** The names of values that hold a phone number in an answer: mobile, to_mobile, alternatePhone… */
const PHONE_KEY = /(^|_)(mobile|phone)$|(Mobile|Phone)$/;

/**
 * A copy of an answer with every phone number in it cut to its last four digits, for answers that
 * leave as data instead of being drawn on a screen (the AI Assistant, DL-5247).
 */
export function maskPhonesIn(value: unknown): unknown {
  if (Array.isArray(value)) return value.map(maskPhonesIn);
  if (!value || typeof value !== "object") return value;
  return Object.fromEntries(
    Object.entries(value).map(([k, v]) => [
      k,
      typeof v === "string" && PHONE_KEY.test(k) ? maskForScreen(v) : maskPhonesIn(v),
    ]),
  );
}
