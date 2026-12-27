import { displayPhone, telHref as coreTelHref } from "@/core/phone";

// A number to dial. Apart from model.ts, so that a page without one does without the rules of all
// countries' phone numbers (DL-5751).

/**
 * A mobile number written for reading aloud and dialling by hand: "98470 12345", or its last four
 * digits when the company hides numbers on screen (standard 6.1 section 12.6). The tel: link
 * (telHref) always keeps the full number.
 */
export function formatDialNumber(mobile: string): string {
  return displayPhone(mobile);
}

/** The tel: link for a stored +country number (an older national value takes the company's code). */
export function telHref(mobile: string, countryCode: string): string {
  return coreTelHref(mobile, countryCode);
}
