// Messaging: pure helpers shared by the server and the screens (no database, no secrets).
import { en } from "@/locales/en/index.generated";
import type { Formats } from "@/core/regional/bound";
import { isSoundKey, type SoundKey } from "./sound/sounds";

const EVENT_TEXT = en.messaging.events as unknown as Record<
  string,
  Record<string, string> | string
>;

/** Reasons the database gives for refusing a messaging action (HINT keys). */
export const ERROR_KEYS = [
  "not_signed_in",
  "not_allowed",
  "not_found",
  "value_invalid",
  "no_mobile",
  "template_not_found",
  "ratings_off",
  "rating_not_ready",
  "already_rated",
  "google_not_earned",
  "no_review_link",
  "review_link_invalid",
  "tracking_link_invalid",
  "link_not_ready",
  "external_driver",
  "in_app_always_on",
  "email_always_on",
  "unknown_placeholder",
  "text_required",
  "text_too_long",
  "request_key_used",
  "failed",
] as const;
export type MessagingErrorKey = (typeof ERROR_KEYS)[number];
const KNOWN = new Set<string>(ERROR_KEYS);

export type MessagingResult<T> = { ok: true; data: T } | { ok: false; errors: MessagingErrorKey[] };

export function errorKeysFrom(
  e: { hint?: string | null; code?: string | null } | null,
): MessagingErrorKey[] {
  if (!e) return ["failed"];
  const parts = (e.hint ?? "")
    .split(",")
    .map((p) => p.trim())
    .filter((p) => KNOWN.has(p)) as MessagingErrorKey[];
  if (parts.length) return parts;
  if (e.code === "42501") return ["not_allowed"];
  return ["failed"];
}

export const isUuid = (v: unknown): v is string =>
  typeof v === "string" &&
  /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(v);

/** A link code as HomeDesk makes them (rating and tracking links). */
export const isLinkCode = (v: unknown): v is string =>
  typeof v === "string" && /^[A-Za-z0-9_-]{20,64}$/.test(v);

/**
 * Fills the two link placeholders that only the server can build. A link that is not given is
 * left empty and reported in `empty`, so the screen can warn before WhatsApp opens.
 */
export function fillLinks(
  text: string,
  links: { tracking?: string | null; rating?: string | null },
  empty: string[] = [],
): { text: string; empty: string[] } {
  const missing = [...empty];
  let out = text;
  const parts: [string, string | null | undefined][] = [
    ["tracking link", links.tracking],
    ["rating link", links.rating],
  ];
  for (const [name, value] of parts) {
    const token = `{${name}}`;
    if (out.includes(token)) {
      if (!value) missing.push(name);
      out = out.split(token).join(value ?? "");
    }
  }
  return { text: out.replace(/[ \t]{2,}/g, " ").trim(), empty: missing };
}

/** The customer's tracking page (field module, DL-081) for a link code. */
export const trackingUrl = (origin: string, code: string) => `${origin}/t/${code}`;

/** The wa.me address that opens WhatsApp on this number with the text typed in (section 11.1). */
export function waUrl(number: string, text: string): string {
  const digits = number.replace(/[^0-9]/g, "");
  return `https://wa.me/${digits}?text=${encodeURIComponent(text)}`;
}

/**
 * A tracking link handed back by the field module may be put in a message only when it is this
 * HomeDesk site's own tracking page.
 */
export function isOwnTrackingLink(link: string, origin: string): boolean {
  try {
    const u = new URL(link);
    return (
      u.origin === origin && /^\/t\/[A-Za-z0-9_-]{20,64}$/.test(u.pathname) && !u.search && !u.hash
    );
  } catch {
    return false;
  }
}

export const ratingUrl = (origin: string, code: string) => `${origin}/r/${code}`;

/** Star rows the rating page shows for each kind of workspace (section 11.2). */
export type WorkspaceType = "product_delivery" | "service";
export const starRows = (type: WorkspaceType) =>
  type === "product_delivery" ? (["product", "driver"] as const) : (["service"] as const);

export function validStars(v: unknown): v is 1 | 2 | 3 | 4 | 5 {
  return typeof v === "number" && Number.isInteger(v) && v >= 1 && v <= 5;
}

/** A notification row as the bell gets it. */
export interface BellItem {
  id: string;
  event_key: string;
  params: Record<string, unknown>;
  link_path: string | null;
  created_at: string;
  read_at: string | null;
  /** The company's own text for this alert, values filled in (standard 6.1 §11.4), when it has one. */
  custom_text?: string;
  /** For a pending lead notice: the workspace's sound, or null when its sound is off (DL-175). */
  sound?: { key: string; volume: number } | null;
}

/**
 * The sound the bell plays after a check (DL-175): the workspace sound of the first unread
 * pending lead notice (new lead or reminder) that was not there at the last check. Nothing on
 * the first check after a page opens, so opening HomeDesk does not ring for old notices; one
 * sound per check, however many leads arrived.
 */
export function soundToPlay(
  items: BellItem[],
  seenBefore: Set<string> | null,
): { key: SoundKey; volume: number } | null {
  if (!seenBefore) return null;
  for (const i of items) {
    if (i.read_at || !ALERT_EVENTS.has(i.event_key) || seenBefore.has(i.id)) continue;
    if (i.sound && isSoundKey(i.sound.key)) return { key: i.sound.key, volume: i.sound.volume };
  }
  return null;
}

/** Events the bell shows as a prominent alert as well (Ibrahim's requirement 5). */
export const ALERT_EVENTS = new Set(["jobs.pending_lead_waiting", "jobs.pending_lead_reminder"]);

/** Events that go out as a push: the same list as the database's app.push_events(). The device
 * asks for the newest of these, so a push never shows a bell-only notice (review N6). */
export const PUSH_EVENTS = [
  "access.account_locked",
  "jobs.pending_lead_waiting",
  "jobs.pending_lead_reminder",
  "jobs.verification_needed",
  "jobs.job_assigned",
  "jobs.job_dispatched",
  "jobs.cancel_requested",
  "jobs.job_cancelled",
  "jobs.delay_not_dispatched",
  "jobs.delay_not_completed",
  "money.cash_overdue",
  "money.driver_cash_over_limit",
  "messaging.low_rating",
  "messaging.sms_credits_low",
  "jobs.complaint_assigned",
  "jobs.complaint_escalated_bm",
  "jobs.complaint_escalated_ow",
  "insights.morning_briefing",
  "jobs.recurring_paused",
  "jobs.recurring_paused_many",
  "jobs.recurring_missed",
  "jobs.recurring_ending",
] as const;

/** What a push shows to one person: the company's events, and every new order when they chose it (DL-5932). */
export function pushEventsFor(
  companyEvents: Iterable<string>,
  newOrdersSince: string | null | undefined,
): string[] {
  const events = new Set(companyEvents);
  if (newOrdersSince) events.add("jobs.new_job");
  return [...events];
}

/** The language key for a rating link that can no longer be used. */
export function rateStateKey(state: string): string {
  if (state === "used") return "messaging.rate.used";
  if (state === "expired") return "messaging.rate.expired";
  if (state === "replaced") return "messaging.rate.replaced";
  return "messaging.rate.notFound";
}

const MONEY_FIGURES = ["amount", "received", "held", "difference"];

/** The language key and values for a notification's text. */
export function bellText(
  item: Pick<BellItem, "event_key" | "params">,
  formats: Pick<Formats, "duration" | "money" | "day">,
): {
  key: string;
  vars: Record<string, string>;
} {
  const vars: Record<string, string> = {};
  for (const [k, v] of Object.entries(item.params ?? {})) {
    if (typeof v === "string" || typeof v === "number") vars[k] = String(v);
  }
  // Money events carry plain figures; each reader sees them as their company writes them.
  if (item.event_key.startsWith("money.")) {
    for (const k of MONEY_FIGURES) if (vars[k] !== undefined) vars[k] = formats.money(vars[k]);
    if (vars.day) vars.day = formats.day(vars.day);
  }
  // "3 h 5 min", not "185 min".
  if (vars.minutes)
    vars.length = formats.duration(Number(vars.minutes), {
      hoursOnly: item.event_key.startsWith("jobs.delay_"),
    });
  if (/^\d{4}-\d{2}-\d{2}$/.test(vars.day ?? "")) vars.date = formats.day(vars.day);
  const [module, name] = /^[a-z_]+\.[a-z_]+$/.test(item.event_key) ? item.event_key.split(".") : [];
  const group = module ? EVENT_TEXT[module] : undefined;
  // An event can have several wordings (a quiet day, a day not closed); one it does not know falls
  // back to its plain one.
  const worded = `${name}_${vars.variant}`;
  const has = (k: string) =>
    typeof group === "object" && Object.hasOwn(group, k) && typeof group[k] === "string";
  const event = vars.variant && has(worded) ? worded : name;
  const known = event !== undefined && has(event);
  return { key: known ? `messaging.events.${module}.${event}` : "messaging.events.fallback", vars };
}

/** A link inside HomeDesk only; anything else opens nothing. */
export function safeLinkPath(p: string | null | undefined): string | null {
  return typeof p === "string" && /^\/(?!\/)[A-Za-z0-9/_\-?=&.]*$/.test(p) && p.length <= 300
    ? p
    : null;
}

/**
 * Where a notice leads on the field screens: the field page of the same thing. The cancelled order
 * goes to the person who was to do it, so it opens as their job, not as the desk's order page.
 */
export function fieldLink(item: Pick<BellItem, "event_key" | "link_path">): string | null {
  const link = safeLinkPath(item.link_path);
  if (link === "/announcements") return "/field/announcements";
  if (item.event_key === "jobs.job_cancelled" && link?.startsWith("/jobs/")) return `/field${link}`;
  return link;
}

/** "just now", "5 min ago", "3 h ago", "2 d ago" (language keys with a number). */
export function agoKey(fromIso: string, now: number): { key: string; n: number } {
  const s = Math.max(0, Math.floor((now - Date.parse(fromIso)) / 1000));
  if (s < 60) return { key: "messaging.bell.justNow", n: 0 };
  if (s < 3600) return { key: "messaging.bell.minutesAgo", n: Math.floor(s / 60) };
  if (s < 86400) return { key: "messaging.bell.hoursAgo", n: Math.floor(s / 3600) };
  return { key: "messaging.bell.daysAgo", n: Math.floor(s / 86400) };
}
