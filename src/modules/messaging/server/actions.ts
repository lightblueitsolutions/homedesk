"use server";

import { headers } from "next/headers";
import { can, getAccess, type StaffAccess } from "@/core/auth/access";
import { TEXT_LIMITS, eventByKey, unknownPlaceholders } from "@/core/notifications/catalogue";
import { forgetCompanyAlerts } from "./company-texts";
import { visitorIp } from "@/core/auth/request";
import { currentSessionId } from "@/core/auth/sign-in";
import { t } from "@/core/i18n";
import {
  errorKeysFrom,
  fillLinks,
  isLinkCode,
  isUuid,
  ratingUrl,
  trackingUrl,
  waUrl,
  type MessagingResult,
} from "../model";
import { keyedDoor } from "@/core/idempotency/server";

// Server actions for messaging. Each one checks who is signed in and the shape of what the screen
// sent, then goes through ONE server-only database call (messaging_action) that acts as the
// person's live session and records the visitor's verified internet address (DL-074 design). The
// database checks every permission and rule again; its refusals come back as language keys.

type Ctx = { me: StaffAccess; sessionId: string; ip: string | null; origin: string };

async function ctx(): Promise<Ctx | null> {
  const me = await getAccess();
  if (!me || me.kind !== "staff") return null;
  const sessionId = await currentSessionId();
  if (!sessionId) return null;
  const h = await headers();
  return { me, sessionId, ip: visitorIp(h), origin: origin(h) };
}

/** This site's address for links sent to customers: the configured one, else this request's. */
function origin(h: { get(name: string): string | null }): string {
  const configured = process.env.NEXT_PUBLIC_SITE_URL?.trim();
  if (configured) {
    try {
      return new URL(configured).origin;
    } catch {
      // fall through
    }
  }
  const host = h.get("x-forwarded-host") ?? h.get("host") ?? "localhost:3000";
  const proto = h.get("x-forwarded-proto") ?? (host.startsWith("localhost") ? "http" : "https");
  return `${proto}://${host}`;
}

async function call<T>(
  c: Ctx,
  action: string,
  args: Record<string, unknown>,
  requestKey?: unknown,
): Promise<MessagingResult<T>> {
  const { data, error } = await keyedDoor(
    "messaging_action",
    c.sessionId,
    c.ip,
    action,
    args,
    requestKey ?? (args as { request_key?: unknown }).request_key,
  );
  if (error) return { ok: false, errors: errorKeysFrom(error) };
  return { ok: true, data: (data as { data: T }).data };
}

/** Removes the gap a blank name leaves ("Hello , thank you" reads "Hello, thank you"). */
const tidy = (s: string) =>
  s
    .replace(/[ \t]{2,}/g, " ")
    .replace(/ ,/g, ",")
    .trim();

const notSignedIn = <T>(): MessagingResult<T> => ({ ok: false, errors: ["not_signed_in"] });
const invalid = <T>(): MessagingResult<T> => ({ ok: false, errors: ["value_invalid"] });

/** What the screen shows before WhatsApp opens: the message, its wa.me address, blank parts. */
export interface PreparedMessage {
  url: string;
  text: string;
  empty: string[];
}

type Filled = {
  number: string;
  text: string | null;
  empty: string[];
  rating_token?: string | null;
  tracking_token?: string | null;
  /** An outside driver, and the customer pays no delivery fee (DL-5906). */
  extra_charge_notice?: boolean;
  trade_name?: string;
};

/** A message template button (section 11.1). A template with {tracking link} gets a fresh link
 * from the field module in the same database call; the server turns its code into this site's
 * own tracking page address. */
export async function openTemplate(
  input: {
    jobId: string;
    templateId: string;
  },
  requestKey: string,
): Promise<MessagingResult<PreparedMessage>> {
  const c = await ctx();
  if (!c) return notSignedIn();
  if (!isUuid(input?.jobId) || !isUuid(input?.templateId)) return invalid();
  const r = await call<Filled>(
    c,
    "open_template",
    {
      job_id: input.jobId,
      template_id: input.templateId,
    },
    requestKey,
  );
  if (!r.ok) return r;
  const filled = fillLinks(
    [r.data.text ?? "", r.data.extra_charge_notice ? t("messaging.panel.extraCharge") : ""]
      .filter(Boolean)
      .join(" "),
    {
      tracking: isLinkCode(r.data.tracking_token)
        ? trackingUrl(c.origin, r.data.tracking_token)
        : null,
      rating: r.data.rating_token ? ratingUrl(c.origin, r.data.rating_token) : null,
    },
    r.data.empty ?? [],
  );
  return { ok: true, data: { ...filled, url: waUrl(r.data.number, filled.text) } };
}

/** "Send rating link" (section 11.2): the Completed template, or a plain text when there is none. */
export async function sendRatingLink(
  input: {
    jobId: string;
  },
  requestKey: string,
): Promise<MessagingResult<PreparedMessage>> {
  const c = await ctx();
  if (!c) return notSignedIn();
  if (!isUuid(input?.jobId)) return invalid();
  const r = await call<Filled & { customer_name?: string }>(
    c,
    "send_rating_link",
    {
      job_id: input.jobId,
    },
    requestKey,
  );
  if (!r.ok) return r;
  const link = ratingUrl(c.origin, r.data.rating_token ?? "");
  let filled: { text: string; empty: string[] };
  if (r.data.text && r.data.text.includes("{rating link}")) {
    filled = fillLinks(r.data.text, { rating: link }, r.data.empty ?? []);
  } else {
    // No Completed template with the link: the plain fallback text, with the link in it.
    const base = r.data.text
      ? `${r.data.text} ${link}`
      : t("messaging.fallback.rating", {
          name: r.data.customer_name ?? "",
          trade: r.data.trade_name ?? "",
          link,
        });
    filled = { text: tidy(base), empty: r.data.empty ?? [] };
  }
  return { ok: true, data: { ...filled, url: waUrl(r.data.number, filled.text) } };
}

/** The Google review prompt (section 11.3). */
export async function openGoogleReview(
  input: {
    jobId: string;
  },
  requestKey: string,
): Promise<MessagingResult<PreparedMessage>> {
  const c = await ctx();
  if (!c) return notSignedIn();
  if (!isUuid(input?.jobId)) return invalid();
  const r = await call<{ number: string; link: string; customer_name: string; trade_name: string }>(
    c,
    "open_google_review",
    { job_id: input.jobId },
    requestKey,
  );
  if (!r.ok) return r;
  const text = tidy(
    t("messaging.fallback.google", {
      name: r.data.customer_name,
      trade: r.data.trade_name,
      link: r.data.link,
    }),
  );
  return { ok: true, data: { text, empty: [], url: waUrl(r.data.number, text) } };
}

export interface RatingSettingsInput {
  isRatingRequestSent: boolean;
  ratingVisibility: "by_role" | "by_named_users";
  googleReviewPromptAfter: "five_stars" | "any_rating";
  viewers: { staffId: string; isEnabled: boolean }[];
}

/** Company rating settings (Owner only; the database checks again). */
export async function saveRatingSettings(
  input: RatingSettingsInput,
  requestKey: string,
): Promise<MessagingResult<null>> {
  const c = await ctx();
  if (!c) return notSignedIn();
  if (
    typeof input?.isRatingRequestSent !== "boolean" ||
    !["by_role", "by_named_users"].includes(input.ratingVisibility) ||
    !["five_stars", "any_rating"].includes(input.googleReviewPromptAfter) ||
    !Array.isArray(input.viewers) ||
    input.viewers.length > 500 ||
    !input.viewers.every((v) => isUuid(v?.staffId) && typeof v.isEnabled === "boolean")
  )
    return invalid();
  const r = await call<unknown>(
    c,
    "save_rating_settings",
    {
      settings: {
        is_rating_request_sent: input.isRatingRequestSent,
        rating_visibility: input.ratingVisibility,
        google_review_prompt_after: input.googleReviewPromptAfter,
        viewers: input.viewers.map((v) => ({ staff_id: v.staffId, is_enabled: v.isEnabled })),
      },
    },
    requestKey,
  );
  return r.ok ? { ok: true, data: null } : r;
}

/** A branch's Google review link (Owner, or that branch's manager). */
export async function saveReviewLink(
  input: {
    branchId: string;
    link: string;
  },
  requestKey: string,
): Promise<MessagingResult<null>> {
  const c = await ctx();
  if (!c) return notSignedIn();
  if (!isUuid(input?.branchId) || typeof input.link !== "string" || input.link.length > 500)
    return invalid();
  const r = await call<unknown>(
    c,
    "set_review_link",
    {
      branch_id: input.branchId,
      link: input.link,
    },
    requestKey,
  );
  return r.ok ? { ok: true, data: null } : r;
}

/** Company notification channels (standard 11): Owner only; in-app always stays on. */
export async function saveNotificationChannels(
  isPushOn: boolean,
  requestKey: string,
): Promise<MessagingResult<{ is_push_on: boolean }>> {
  const c = await ctx();
  if (!c) return notSignedIn();
  if (typeof isPushOn !== "boolean") return invalid();
  // Checked here and again in the database (review S5).
  if (!c.me.isOwner) return { ok: false, errors: ["not_allowed"] };
  return call<{ is_push_on: boolean }>(c, "save_channels", { push: isPushOn }, requestKey);
}

/** Owner, or the manage-settings right: checked here and again in the database (review S5). */
const mayManageNotifications = (me: StaffAccess) => me.isOwner || can(me, "access.manage_settings");

/** Company email switch beside browser push (standard 6.1 §11.2): Owner only. */
export async function saveEmailChannel(
  isEmailOn: boolean,
  requestKey: string,
): Promise<MessagingResult<{ is_push_on: boolean; is_email_on: boolean }>> {
  const c = await ctx();
  if (!c) return notSignedIn();
  if (typeof isEmailOn !== "boolean") return invalid();
  if (!c.me.isOwner) return { ok: false, errors: ["not_allowed"] };
  return call(c, "save_channels", { email: isEmailOn }, requestKey);
}

/** One event's browser push or email on or off (standard 6.1 §11.3). */
export async function saveEventChannel(
  input: { eventKey: string; channel: "push" | "email"; isOn: boolean },
  requestKey: string,
): Promise<MessagingResult<{ event_key: string; channel: string; is_on: boolean }>> {
  const c = await ctx();
  if (!c) return notSignedIn();
  const ev = eventByKey(input?.eventKey);
  if (
    !ev ||
    ev.audience !== "staff" ||
    (input.channel !== "push" && input.channel !== "email") ||
    typeof input.isOn !== "boolean"
  )
    return invalid();
  if (!mayManageNotifications(c.me)) return { ok: false, errors: ["not_allowed"] };
  const r = await call<{ event_key: string; channel: string; is_on: boolean }>(
    c,
    "save_event_channel",
    { event_key: ev.key, channel: input.channel, is_on: input.isOn },
    requestKey,
  );
  if (r.ok) forgetCompanyAlerts(c.me.tenantId);
  return r;
}

/** One event's company text for a channel, or back to the default (standard 6.1 §11.4). */
export async function saveNotificationText(
  input: {
    eventKey: string;
    channel: "in_app" | "email";
    subject?: string | null;
    body?: string | null;
    reset?: boolean;
  },
  requestKey: string,
): Promise<MessagingResult<{ is_default: boolean }>> {
  const c = await ctx();
  if (!c) return notSignedIn();
  const ev = eventByKey(input?.eventKey);
  if (!ev || ev.audience !== "staff" || (input.channel !== "in_app" && input.channel !== "email"))
    return invalid();
  if (!mayManageNotifications(c.me)) return { ok: false, errors: ["not_allowed"] };
  const reset = input.reset === true;
  const body = typeof input.body === "string" ? input.body.trim() : "";
  const subject = typeof input.subject === "string" ? input.subject.trim() : "";
  if (!reset) {
    if (!body) return { ok: false, errors: ["text_required"] };
    if (unknownPlaceholders(ev, `${subject} ${body}`).length)
      return { ok: false, errors: ["unknown_placeholder"] };
    const max = input.channel === "in_app" ? TEXT_LIMITS.in_app : TEXT_LIMITS.email_body;
    if (body.length > max || subject.length > TEXT_LIMITS.email_subject)
      return { ok: false, errors: ["text_too_long"] };
  }
  const r = await call<{ is_default: boolean }>(
    c,
    "save_template",
    reset
      ? { event_key: ev.key, channel: input.channel, reset: true }
      : {
          event_key: ev.key,
          channel: input.channel,
          body,
          ...(input.channel === "email" && subject ? { subject } : {}),
        },
    requestKey,
  );
  if (r.ok) forgetCompanyAlerts(c.me.tenantId);
  return r;
}
