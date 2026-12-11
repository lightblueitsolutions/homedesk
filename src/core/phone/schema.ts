// The shared phone schema (standard 12.4, DL-2645). For any new form or server action that takes a
// phone number: it gives the same +country number and the same validity rule as the phone box
// (isValidPhone). Existing saves normalise in the database (app.normalise_phone and
// app.phone_is_valid); the CHECK on every phone column is the last line.
import { z } from "zod";
import { toE164, isValidPhone, type PhoneKind } from "./phone";

/**
 * A required phone field: any typed form becomes a +country number with `defaultCode`, then must
 * be a complete number. The error message is a language key.
 */
export function phoneSchema(defaultCode: string, kind: PhoneKind = "mobile") {
  return z
    .string()
    .transform((raw) => toE164(raw, defaultCode) ?? "")
    .refine((v) => isValidPhone(v, kind), { message: "core.phone.invalid" });
}

/** The same, for a field that may be left empty (empty becomes null). */
export function optionalPhoneSchema(defaultCode: string, kind: PhoneKind = "mobile") {
  return z
    .string()
    .nullish()
    .transform((raw) => toE164(raw ?? "", defaultCode))
    .refine((v) => v === null || isValidPhone(v, kind), { message: "core.phone.invalid" });
}

/** Parse one value; null when it is not a valid number. */
export function normalisePhoneInput(
  raw: string | null | undefined,
  defaultCode: string,
  kind: PhoneKind = "mobile",
): string | null {
  const r = phoneSchema(defaultCode, kind).safeParse(raw ?? "");
  return r.success ? r.data : null;
}
