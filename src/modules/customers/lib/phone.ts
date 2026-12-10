/**
 * Phone numbers are kept as national digits, the same way the database does it
 * (app.normalise_phone): "+91 98470 12345", "098470 12345" and "9847012345" are one number.
 */
export function normalisePhone(raw: string | null | undefined, countryCode = "+91"): string | null {
  const input = (raw ?? "").trim();
  let digits = input.replace(/\D/g, "");
  const cc = countryCode.replace(/\D/g, "");
  if (!digits) return null;
  if (cc && input.startsWith("+") && digits.startsWith(cc)) digits = digits.slice(cc.length);
  else if (cc && digits.startsWith(`00${cc}`)) digits = digits.slice(cc.length + 2);
  else if (cc === "91" && digits.length === 12 && digits.startsWith("91")) digits = digits.slice(2);
  if (cc === "91" && digits.length === 11 && digits.startsWith("0")) digits = digits.slice(1);
  return digits;
}

/** A complete mobile number for the tenant's country: the country's own rule where one is configured, 6 to 15 digits otherwise. */
export function isCompleteMobile(digits: string | null, countryCode = "+91"): boolean {
  if (!digits) return false;
  if (countryCode === "+91") return /^[6-9][0-9]{9}$/.test(digits);
  return /^[0-9]{6,15}$/.test(digits);
}

/** Last four digits only, for anything that could end up in a log. */
export function maskPhone(digits: string | null | undefined): string {
  return digits ? `******${digits.slice(-4)}` : "";
}

/** Grouped for reading: 98470 12345. */
export function formatPhone(digits: string | null | undefined): string {
  if (!digits) return "";
  return digits.length === 10 ? `${digits.slice(0, 5)} ${digits.slice(5)}` : digits;
}
