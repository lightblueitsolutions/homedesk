import { t } from "@/core/i18n";

const REASONS = [
  "idle",
  "signed_out_everywhere",
  "disabled",
  "locked",
  "password_changed",
  "too_many_code_tries",
  "signed_out",
  "ended",
];

/** The plain-words note for why someone is back on the sign-in screen. */
export function reasonNotice(reason: string | string[] | undefined): string | undefined {
  const r = Array.isArray(reason) ? reason[0] : reason;
  return r && REASONS.includes(r) ? t(`access.signIn.reasons.${r}`) : undefined;
}

export function oneParam(v: string | string[] | undefined): string | undefined {
  return Array.isArray(v) ? v[0] : v;
}
