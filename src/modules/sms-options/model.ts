// SMS options (Phase 3 section 14): the customer's code to cancel, a code to the new number when a
// customer's mobile changes, and the rating and tracking links by SMS. Shared by the screens, the
// server actions and the tests. The database checks every rule again; these checks only save a
// round trip and give the same language keys.

export const SMS_OPTION_ERRORS = [
  "not_signed_in",
  "not_allowed",
  "not_found",
  "value_invalid",
  "request_key_used",
  "failed",
  "reason_required",
  "reason_text_required",
  "job_ended",
  "cancel_pending",
  "cancel_code_not_needed",
  "no_mobile",
  "code_invalid",
  "code_wrong",
  "code_no_answer",
  "code_expired",
  "code_too_many_tries",
  "code_used",
  "otp_not_found",
  "otp_used",
  "otp_not_verified",
  "otp_expired",
  "otp_too_many",
  "otp_wait",
  "sms_unavailable",
  "sms_not_sent",
  "sms_no_credits",
  "sms_no_template",
  "sms_mobile_invalid",
  "sms_country_unsupported",
  "sms_option_off",
  "sms_link_unavailable",
  "sms_just_sent",
  "mobile_code_required",
  "mobile_code_not_needed",
  "mobile_invalid",
  "mobile_same",
  "mobile_taken",
  "ratings_off",
  "rating_not_ready",
  "already_rated",
  "external_driver",
  "link_not_ready",
] as const;
export type SmsOptionError = (typeof SMS_OPTION_ERRORS)[number];
const KNOWN = new Set<string>(SMS_OPTION_ERRORS);

export type SmsOptionResult<T> =
  { ok: true; data: T } | { ok: false; errors: SmsOptionError[]; otherCustomerId?: string };

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
export const isUuid = (v: unknown): v is string => typeof v === "string" && UUID.test(v);

/** A typed one-time code: exactly 6 digits (spaces ignored). Null when it is not one. */
export function parseCode(v: unknown): string | null {
  if (typeof v !== "string") return null;
  const s = v.replace(/\s+/g, "");
  return /^[0-9]{6}$/.test(s) ? s : null;
}

/** The database's refusal as language keys (its HINT), else a general key from the error code. */
export function smsOptionErrorKeys(
  e: { hint?: string | null; code?: string | null; message?: string | null } | null,
): { errors: SmsOptionError[]; otherCustomerId?: string } {
  if (!e) return { errors: ["failed"] };
  const hint = (e.hint ?? "").trim();
  // A new number that belongs to another customer: the hint is that customer's id (offer Merge).
  if (e.code === "23505" && UUID.test(hint))
    return { errors: ["mobile_taken"], otherCustomerId: hint };
  const parts = hint
    .split(",")
    .map((p) => p.trim())
    .filter((p) => KNOWN.has(p)) as SmsOptionError[];
  if (parts.length) return { errors: parts };
  if (e.code === "42501") return { errors: ["not_allowed"] };
  if (e.code === "P0002") return { errors: ["not_found"] };
  if (e.code === "22023") return { errors: ["value_invalid"] };
  if (e.code === "23514" && /already the customer/i.test(e.message ?? ""))
    return { errors: ["mobile_same"] };
  if (e.code === "23514" && /valid mobile/i.test(e.message ?? ""))
    return { errors: ["mobile_invalid"] };
  if (e.code === "23514" && /reason/i.test(e.message ?? "")) return { errors: ["reason_required"] };
  return { errors: ["failed"] };
}

/** The server's check of a typed code (public.sms_otp_verify) as a language key. */
export function codeAnswerKey(answer: string): SmsOptionError {
  switch (answer) {
    case "wrong":
      return "code_wrong";
    case "expired":
      return "code_expired";
    case "too_many_tries":
      return "code_too_many_tries";
    case "used":
      return "code_used";
    case "not_found":
      return "otp_not_found";
    default:
      return "failed";
  }
}

/**
 * The address links sent by SMS start with: the CONFIGURED site address only (never the address a
 * visitor's request names), https, no path. Null when it is not set up, so link SMS stay off.
 */
export function linkBaseFrom(configured: string | undefined | null): string | null {
  const raw = (configured ?? "").trim();
  if (!raw) return null;
  try {
    const u = new URL(raw);
    if (u.protocol !== "https:" || u.username || u.password) return null;
    return u.origin.toLowerCase();
  } catch {
    return null;
  }
}

/** What a staff screen may know: which SMS options it can offer right now. */
export interface SmsOptionsView {
  /** The company asks for the customer's code to cancel, and a code can be sent now. */
  cancelByCode: boolean;
  /** The company asks for the customer's code, but no SMS can be sent now (cancel waits for a manager). */
  cancelCodeUnavailable: boolean;
  /** A code to the new number is needed to change a customer's mobile. */
  mobileCode: boolean;
  /** "Send by SMS" for the rating link. */
  ratingBySms: boolean;
  /** "Send by SMS" for the tracking link. */
  trackingBySms: boolean;
}

export const NO_SMS_OPTIONS: SmsOptionsView = {
  cancelByCode: false,
  cancelCodeUnavailable: false,
  mobileCode: false,
  ratingBySms: false,
  trackingBySms: false,
};

/**
 * Combines the company's switches (public.sms_options), whether SMS can be sent now per kind
 * (smsAvailable: gateway set up, credits, registered texts) and whether links can be built.
 */
export function smsOptionsView(
  switches: {
    rating_link_by_sms?: unknown;
    tracking_link_by_sms?: unknown;
    mobile_code_needed?: unknown;
    cancel_by_code?: unknown;
  } | null,
  events: Record<string, boolean>,
  linkBase: string | null,
): SmsOptionsView {
  if (!switches) return NO_SMS_OPTIONS;
  const askCode = switches.cancel_by_code === true;
  const cancelSms = events.otp_cancel === true;
  return {
    cancelByCode: askCode && cancelSms,
    cancelCodeUnavailable: askCode && !cancelSms,
    mobileCode: switches.mobile_code_needed === true && events.otp_mobile_change === true,
    ratingBySms: switches.rating_link_by_sms === true && events.rating_link === true && !!linkBase,
    trackingBySms:
      switches.tracking_link_by_sms === true && events.tracking_link === true && !!linkBase,
  };
}

/** The Owner's switches on the SMS page. */
export interface SmsSwitches {
  ratingLinkBySms: boolean;
  trackingLinkBySms: boolean;
  mobileChangeCode: boolean;
}
