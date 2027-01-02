// SMS credits and registered texts (Phase 3 section 3). Shared by the screens, the server actions and
// the tests. The database checks every rule again; these checks only save a round trip and give the
// same language keys.

/** What an SMS is for. Each later Phase 3 step sends its own (codes: step 3, 9, 14; links: step 14). */
export const SMS_EVENTS = [
  "otp_points_redeem",
  "otp_booking",
  "otp_cancel",
  "otp_mobile_change",
  "rating_link",
  "tracking_link",
] as const;
export type SmsEvent = (typeof SMS_EVENTS)[number];
export const isSmsEvent = (v: unknown): v is SmsEvent =>
  typeof v === "string" && (SMS_EVENTS as readonly string[]).includes(v);

export const SMS_LANGUAGES = ["en", "ml"] as const;
export type SmsLanguage = (typeof SMS_LANGUAGES)[number];

export const SMS_ERRORS = [
  "not_signed_in",
  "not_allowed",
  "value_invalid",
  "failed",
  "credits_invalid",
  "note_required",
  "tenant_not_found",
  "entry_not_found",
  "sms_no_credits",
  "dlt_id_invalid",
  "body_invalid",
  "body_one_value",
  "body_link_value",
  "template_not_found",
] as const;
export type SmsErrorKey = (typeof SMS_ERRORS)[number];
const KNOWN = new Set<string>(SMS_ERRORS);

export type SmsResult<T> = { ok: true; data: T } | { ok: false; errors: SmsErrorKey[] };

/** The database's refusal as language keys (its HINT), else a general key from the error code. */
export function smsErrorKeys(
  e: { hint?: string | null; code?: string | null } | null,
): SmsErrorKey[] {
  if (!e) return ["failed"];
  const parts = (e.hint ?? "")
    .split(",")
    .map((p) => p.trim())
    .filter((p) => KNOWN.has(p)) as SmsErrorKey[];
  if (parts.length) return parts;
  if (e.code === "42501") return ["not_allowed"];
  if (e.code === "22023") return ["value_invalid"];
  return ["failed"];
}

export const MAX_CREDITS = 1_000_000;
export const VAR = "{#var#}";
/** DLT's link value type: the place for a rating or tracking link (DL-1553). */
export const URL_VAR = "{#url#}";

/** Credits as typed: a whole number from 1 to 1,000,000 (digits only, no separators). */
export function parseCredits(v: unknown): number | null {
  const s = typeof v === "number" ? String(v) : typeof v === "string" ? v.trim() : "";
  if (!/^[0-9]{1,7}$/.test(s)) return null;
  const n = Number(s);
  return n >= 1 && n <= MAX_CREDITS ? n : null;
}

export const isNote = (v: unknown): v is string =>
  typeof v === "string" && v.trim().length >= 1 && v.trim().length <= 300;
export const isDltId = (v: unknown): v is string =>
  typeof v === "string" && /^[0-9]{6,30}$/.test(v.trim());

/** Places for values in a registered text. */
export const varCount = (body: string): number => body.split(VAR).length - 1;
/** Places for a link in a registered text. */
export const urlCount = (body: string): number => body.split(URL_VAR).length - 1;

/** Problems with a registered text as typed, in the database's words (empty when it is fine). */
export function templateProblems(input: {
  event: string;
  dltId: string;
  body: string;
}): SmsErrorKey[] {
  const out: SmsErrorKey[] = [];
  if (!isSmsEvent(input.event)) out.push("value_invalid");
  if (!isDltId(input.dltId)) out.push("dlt_id_invalid");
  const body = input.body.trim();
  if (body.length < 10 || body.length > 640 || varCount(body) + urlCount(body) < 1)
    out.push("body_invalid");
  else if (input.event.startsWith("otp_") && (varCount(body) !== 1 || urlCount(body) !== 0))
    out.push("body_one_value");
  else if (
    (input.event === "rating_link" || input.event === "tracking_link") &&
    (urlCount(body) !== 1 || varCount(body) > 1)
  )
    out.push("body_link_value");
  return out;
}

// The GSM alphabet: plain English and a few European letters. Anything else (Malayalam) is sent
// as Unicode, with fewer characters per SMS. Same rule as the database's app.sms_segments.
const GSM = /^[A-Za-z0-9 @£$¥èéùìòÇ\nØø\rÅåΔ_ΦΓΛΩΠΨΣΘΞÆæßÉ!"#¤%&'()*+,./:;<=>?¡ÄÖÑÜ§¿äöñüà-]*$/;

/** Number of SMS parts (and so credits) a text takes. */
export function segmentsOf(text: string): number {
  const n = [...text].length;
  if (GSM.test(text)) return n <= 160 ? 1 : Math.ceil(n / 153);
  return n <= 70 ? 1 : Math.ceil(n / 67);
}

/** The 20% mark (section 3.2): true when the balance is at or below a fifth of the last top-up. */
export const isLow = (balance: number, lastTopUp: number): boolean =>
  lastTopUp > 0 && balance * 5 <= lastTopUp;

export type CreditEntryKind =
  "top_up" | "used" | "returned" | "correction_plus" | "correction_minus";

export interface CreditEntry {
  id: string;
  kind: CreditEntryKind;
  signedCredits: number;
  note: string | null;
  createdAt: string;
}

export interface SmsCredits {
  balance: number;
  lastTopUp: number;
  lowAlertSentAt: string | null;
  entries: CreditEntry[];
}

export interface SmsTemplate {
  id: string;
  event: SmsEvent;
  language: SmsLanguage;
  dltId: string;
  body: string;
  isActive: boolean;
  createdAt: string;
}

export interface SmsMessage {
  id: string;
  event: string;
  /** Null once the person's details were removed (DL-6046). */
  toMobile: string | null;
  bodyShown: string;
  credits: number;
  status: "queued" | "sent" | "failed";
  createdAt: string;
}

/** A mobile shown with its middle hidden (the Owner's message list): 91987•••••10. */
export const maskMobile = (m: string): string =>
  m.length <= 7 ? m : `${m.slice(0, -7)}•••••${m.slice(-2)}`;
