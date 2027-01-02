/**
 * The notification event catalogue (standard 6.1 §11.3; DL-3520).
 *
 * One entry per situation that tells someone something. Like the permission catalogue, the
 * product defines its events here, in code; companies only switch channels on or off and edit
 * texts. The database keeps a mirror of the staff events (app.notification_catalogue() in
 * 20261230000800_std61_notification_events.sql, later events added by their own change to its
 * text); a unit test fails the build when the two differ, and
 * another fails it when a database function notifies with a key that is not listed here.
 *
 * Staff events go through one dispatcher, app.notify (§11.1): the bell (in the app) is always
 * on; browser push and email are switched per event. Customer events (SMS, WhatsApp link) keep
 * their own sending rules (DLT-registered SMS texts, per-workspace WhatsApp texts) and are listed
 * here so both settings views show every event in one place (DL-3524).
 */

export type Channel = "in_app" | "push" | "email" | "sms" | "whatsapp_link";
export const CHANNELS: readonly Channel[] = ["in_app", "push", "email", "sms", "whatsapp_link"];

/** Channels whose per-event switch is stored by the notification rules (staff events). */
export const SWITCHABLE: readonly Channel[] = ["push", "email"];
/** Channels whose text a company edits in Template Master (staff events). Push shows the in-app text. */
export const EDITABLE_TEXT: readonly Channel[] = ["in_app", "email"];

/**
 * Notices about the safety of a person's own account: their email has no switch, and the company's
 * email switch does not hold them back (standard 8.1 §11.3, DL-5871). The same list as the
 * database's app.email_always_events().
 */
export const EMAIL_ALWAYS: readonly string[] = [
  "access.two_factor_required",
  "access.two_factor_reset",
  "access.backup_code_used",
];
/** Whether nobody can switch this channel of this event off. */
export const isAlwaysOn = (eventKey: string, channel: Channel): boolean =>
  channel === "in_app" || (channel === "email" && EMAIL_ALWAYS.includes(eventKey));

export type Audience = "staff" | "customer";

export interface NotificationEvent {
  key: string;
  module: string;
  audience: Audience;
  /** Channels this event can use. */
  channels: readonly Channel[];
  /** Channels on by default (in_app is always on for staff events). */
  defaults: readonly Channel[];
  /** Named placeholders its texts may use, e.g. {job_number}. */
  placeholders: readonly string[];
  /** Day the event entered the catalogue; later events show "New" until a company saves them. */
  since: string;
  /**
   * Customer events: where their switches and texts live today (menu id), and the names their own
   * stores use for them (SMS template event, WhatsApp "when used").
   */
  managedAt?: { sms?: string; whatsapp_link?: string };
  source?: { sms?: string; whatsapp_link?: string };
}

/** Events added on or before this day are not "New" (the catalogue's first day). */
export const CATALOGUE_START = "2026-12-12";

const S = CATALOGUE_START;
const STAFF: readonly Channel[] = ["in_app", "push", "email"];
const PUSH: readonly Channel[] = ["in_app", "push"];
const BELL: readonly Channel[] = ["in_app"];

function staff(
  key: string,
  defaults: readonly Channel[],
  placeholders: string[],
): NotificationEvent {
  return {
    key,
    module: key.split(".")[0]!,
    audience: "staff",
    channels: STAFF,
    defaults,
    placeholders,
    since: S,
  };
}

function customer(
  key: string,
  source: { sms?: string; whatsapp_link?: string },
  placeholders: string[],
): NotificationEvent {
  const channels = (["sms", "whatsapp_link"] as const).filter((c) => source[c]);
  return {
    key,
    module: "customers",
    audience: "customer",
    channels,
    defaults: [],
    placeholders,
    since: S,
    source,
    managedAt: {
      ...(source.sms ? { sms: "settings-sms" } : {}),
      ...(source.whatsapp_link ? { whatsapp_link: "messaging-settings" } : {}),
    },
  };
}

export const NOTIFICATION_EVENTS: readonly NotificationEvent[] = [
  // Access
  staff("access.account_locked", PUSH, ["staff_name"]),
  staff("access.contact_changed", BELL, []),
  staff("access.role_changed", BELL, ["locs", "role"]),
  staff("access.staff_document_expiring", BELL, ["date", "name", "type"]),
  staff("access.owner_handover_waiting", BELL, ["staff_name"]),
  staff("access.owner_handover_done", BELL, ["from_name", "to_name"]),
  staff("access.owner_handover_cancelled", BELL, ["staff_name"]),
  staff("access.owner_handover_declined", BELL, ["staff_name"]),
  staff("access.two_factor_required", BELL, ["from"]),
  staff("access.two_factor_reset", BELL, []),
  { ...staff("access.backup_code_used", BELL, ["left"]), since: "2026-12-27" },
  staff("access.password_change_asked", BELL, []),
  { ...staff("access.company_download_asked", BELL, ["staff_name"]), since: "2026-12-27" },
  { ...staff("access.company_download_opened", BELL, ["staff_name"]), since: "2026-12-27" },
  { ...staff("access.company_download_ready", BELL, []), since: "2026-12-27" },
  { ...staff("access.company_download_failed", BELL, []), since: "2026-12-27" },
  // Orders
  staff("jobs.new_job", BELL, ["job_number"]),
  staff("jobs.booking_request", BELL, ["job_number", "workspace"]),
  { ...staff("jobs.callback_due", BELL, ["job_number"]), since: "2026-12-26" },
  staff("jobs.pending_lead_waiting", PUSH, ["job_number", "workspace"]),
  staff("jobs.pending_lead_reminder", PUSH, ["job_number", "length", "workspace"]),
  staff("jobs.verification_needed", PUSH, ["job_number"]),
  staff("jobs.job_assigned", PUSH, ["job_number"]),
  staff("jobs.job_dispatched", PUSH, ["job_number"]),
  staff("jobs.cancel_requested", PUSH, ["job_number"]),
  staff("jobs.job_cancelled", PUSH, ["job_number"]),
  staff("jobs.delay_not_dispatched", PUSH, ["job_number", "length", "workspace"]),
  staff("jobs.delay_not_completed", PUSH, ["job_number", "length", "workspace"]),
  staff("jobs.complaint_assigned", PUSH, ["complaint_number"]),
  staff("jobs.complaint_escalated_bm", PUSH, ["complaint_number", "hours"]),
  staff("jobs.complaint_escalated_ow", PUSH, ["complaint_number", "hours"]),
  // Recurring orders
  { ...staff("jobs.recurring_ending", PUSH, ["date"]), since: "2026-12-27" },
  { ...staff("jobs.recurring_made", BELL, ["count", "branch"]), since: "2026-12-27" },
  { ...staff("jobs.recurring_missed", PUSH, ["count", "branch"]), since: "2026-12-27" },
  { ...staff("jobs.recurring_paused", PUSH, []), since: "2026-12-27" },
  { ...staff("jobs.recurring_paused_many", PUSH, ["count", "branch"]), since: "2026-12-27" },
  // Field
  staff("field.vehicle_clash_overridden", BELL, ["job_number"]),
  // Money
  { ...staff("insights.file_ready", BELL, []), since: "2026-12-26" },
  // Its figures come in several wordings; a text of the company's own can name the day only, because
  // not everybody who gets it may see the figures.
  { ...staff("insights.morning_briefing", PUSH, ["date"]), since: "2026-12-27" },

  staff("money.cash_overdue", PUSH, []),
  staff("money.cash_recorded_for_you", BELL, []),
  staff("money.day_closed", BELL, ["branch", "day", "received", "held", "difference", "reason"]),
  staff("money.day_closed_cash_left", BELL, ["branch", "day", "amount"]),
  staff("money.day_not_closed", BELL, ["branch", "day"]),
  staff("money.driver_cash_over_limit", PUSH, []),
  staff("money.give_back", BELL, ["job_number", "amount"]),
  staff("money.handover_confirmed", BELL, []),
  // Incentives
  { ...staff("earnings.dispute_closed", BELL, ["job_number"]), since: "2026-12-27" },
  { ...staff("earnings.dispute_decided", BELL, ["job_number"]), since: "2026-12-27" },
  { ...staff("earnings.dispute_raised", BELL, ["staff_name", "job_number"]), since: "2026-12-27" },
  { ...staff("earnings.line_corrected", BELL, ["job_number"]), since: "2026-12-27" },
  { ...staff("earnings.signer_left", BELL, ["staff_name", "count"]), since: "2026-12-27" },
  // Messages
  staff("messaging.announcement", BELL, ["title"]),
  staff("messaging.low_rating", PUSH, ["job_number"]),
  staff("messaging.sms_credits_low", PUSH, ["balance"]),
  // Customers and loyalty (staff alerts)
  staff("customers.free_delivery_ending", BELL, ["customer", "ends_on"]),
  staff("loyalty.compensation_waiting", BELL, ["job_number", "length"]),

  // Customer messages (own sending rules, DL-3524)
  customer("customers.job_received", { whatsapp_link: "job_received" }, []),
  customer(
    "customers.tracking_link",
    { sms: "tracking_link", whatsapp_link: "dispatched_tracking" },
    [],
  ),
  customer("customers.rating_link", { sms: "rating_link", whatsapp_link: "completed_rating" }, []),
  customer("customers.verification_needed", { whatsapp_link: "verification_needed" }, []),
  customer("customers.job_cancelled", { whatsapp_link: "cancelled" }, []),
  customer("customers.pay_later_reminder", { whatsapp_link: "pay_later_reminder" }, []),
  customer("customers.cancel_code", { sms: "otp_cancel" }, []),
  customer("customers.mobile_change_code", { sms: "otp_mobile_change" }, []),
  customer("customers.booking_code", { sms: "otp_booking" }, []),
  customer("customers.points_redeem_code", { sms: "otp_points_redeem" }, []),
];

export const STAFF_EVENTS = NOTIFICATION_EVENTS.filter((e) => e.audience === "staff");

export const eventByKey = (key: string) => NOTIFICATION_EVENTS.find((e) => e.key === key);

/** Sample values for the preview (§11.4). Every placeholder in the catalogue has one. */
export const SAMPLE_VALUES: Readonly<Record<string, string>> = {
  staff_name: "Anita Joseph",
  locs: "branches",
  role: "Branch Manager",
  date: "20 Dec 2026",
  name: "Ravi Kumar",
  type: "Driving licence",
  from_name: "Anita Joseph",
  to_name: "Ravi Kumar",
  job_number: "LS-000123",
  workspace: "Home delivery",
  length: "15 min",
  complaint_number: "CM-000045",
  hours: "24",
  count: "3",
  title: "Holiday hours this week",
  balance: "120",
  left: "9",
  customer: "Mary Thomas",
  ends_on: "31 Dec 2026",
  from: "3 Jan 2027, 3:30 PM",
  branch: "City Centre",
  day: "20 Dec 2026",
  received: "₹12,450.00",
  held: "₹1,200.00",
  difference: "₹0.00",
  reason: "Float counted twice",
  amount: "₹1,200.00",
};

/** A text's placeholders, in order of first use. */
export function placeholdersIn(text: string): string[] {
  const seen: string[] = [];
  for (const m of text.matchAll(/\{([^{}]*)\}/g)) {
    const name = m[1]!;
    if (!seen.includes(name)) seen.push(name);
  }
  return seen;
}

/**
 * The default text as a company starts to edit it: a count form such as {hours|hour|hours} becomes
 * its plural, so the editor only ever shows names the company may use.
 */
export function editableText(text: string): string {
  return text.replace(/\{\w+\|[^{}|]*\|([^{}|]*)\}/g, "$1");
}

/** Placeholders a text uses that its event does not offer (these cannot be saved). */
export function unknownPlaceholders(event: NotificationEvent, text: string): string[] {
  return placeholdersIn(text).filter((p) => !event.placeholders.includes(p));
}

/** Fills placeholders with values; a missing value leaves an empty string. Plain text only. */
export function fillTemplate(text: string, values: Readonly<Record<string, string>>): string {
  return text.replace(/\{([a-z_]+)\}/g, (_, k: string) => values[k] ?? "");
}

/** Whether an event shows the "New" badge: added after the start and never saved by the company. */
export function isNewEvent(event: NotificationEvent, savedKeys: ReadonlySet<string>): boolean {
  return event.since > CATALOGUE_START && !savedKeys.has(event.key);
}

/** Text limits per channel, shown while typing (§11.4). */
export const TEXT_LIMITS = { in_app: 300, email_subject: 150, email_body: 2000 } as const;
