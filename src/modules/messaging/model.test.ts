import { describe, expect, it } from "vitest";
import { bellText } from "./bell-text";
import {
  ALERT_EVENTS,
  PUSH_EVENTS,
  fieldLink,
  pushEventsFor,
  agoKey,
  errorKeysFrom,
  fillLinks,
  isLinkCode,
  isOwnTrackingLink,
  ratingUrl,
  safeLinkPath,
  starRows,
  validStars,
  waUrl,
} from "./model";
import { bindFormats, FALLBACK_REGIONAL } from "@/core/regional/bound";
import { t } from "@/core/i18n";
import { en } from "@/locales/en/index.generated";

const formats = bindFormats(FALLBACK_REGIONAL);

describe("fillLinks", () => {
  it("fills the tracking and rating links the server builds", () => {
    const r = fillLinks("Track {tracking link} and rate {rating link}", {
      tracking: "https://hd.example/t/abc",
      rating: "https://hd.example/r/xyz",
    });
    expect(r).toEqual({
      text: "Track https://hd.example/t/abc and rate https://hd.example/r/xyz",
      empty: [],
    });
  });

  it("reports a link it could not fill, together with the database's empty parts", () => {
    const r = fillLinks("Track {tracking link}. Due {x}", {}, ["amount due"]);
    expect(r.text).toBe("Track . Due {x}");
    expect(r.empty).toEqual(["amount due", "tracking link"]);
  });

  it("fills a placeholder used twice", () => {
    expect(fillLinks("{rating link} {rating link}", { rating: "R" }).text).toBe("R R");
  });

  it("leaves text without link placeholders alone", () => {
    expect(fillLinks("Hello", { rating: "R" })).toEqual({ text: "Hello", empty: [] });
  });
});

describe("waUrl", () => {
  it("opens wa.me with the number in digits and the text encoded", () => {
    expect(waUrl("+91 98111 00001", "Hi & bye?\nLine 2")).toBe(
      "https://wa.me/919811100001?text=Hi%20%26%20bye%3F%0ALine%202",
    );
  });
});

describe("links", () => {
  it("accepts only this site's own tracking page", () => {
    const o = "https://homedesk.example";
    expect(isOwnTrackingLink(`${o}/t/${"a".repeat(32)}`, o)).toBe(true);
    expect(isOwnTrackingLink(`https://evil.example/t/${"a".repeat(32)}`, o)).toBe(false);
    expect(isOwnTrackingLink(`${o}/r/${"a".repeat(32)}`, o)).toBe(false);
    expect(isOwnTrackingLink(`${o}/t/${"a".repeat(32)}?x=1`, o)).toBe(false);
    expect(isOwnTrackingLink("not a link", o)).toBe(false);
  });

  it("builds the rating page address and checks link codes", () => {
    expect(ratingUrl("https://hd.example", "c".repeat(32))).toBe(
      `https://hd.example/r/${"c".repeat(32)}`,
    );
    expect(isLinkCode("A-b_".repeat(8))).toBe(true);
    expect(isLinkCode("short")).toBe(false);
    expect(isLinkCode("has space in it 0123456789")).toBe(false);
  });

  it("opens only paths inside HomeDesk from a notification", () => {
    expect(safeLinkPath("/jobs/123")).toBe("/jobs/123");
    expect(safeLinkPath("//evil.example")).toBeNull();
    expect(safeLinkPath("https://evil.example")).toBeNull();
    expect(safeLinkPath("javascript:alert(1)")).toBeNull();
    expect(safeLinkPath(null)).toBeNull();
  });
});

describe("rating rows", () => {
  it("product delivery has Product and Driver rows; service has Service quality", () => {
    expect(starRows("product_delivery")).toEqual(["product", "driver"]);
    expect(starRows("service")).toEqual(["service"]);
  });
  it("stars are whole numbers 1 to 5", () => {
    expect([1, 5].every(validStars)).toBe(true);
    expect([0, 6, 2.5, "5", null].some(validStars)).toBe(false);
  });
});

describe("bell text", () => {
  it("every event the database sends has words in the language file", () => {
    const events = [
      "access.account_locked",
      "access.contact_changed",
      "access.two_factor_reset",
      "access.password_change_asked",
      "jobs.new_job",
      "jobs.pending_lead_waiting",
      "jobs.pending_lead_reminder",
      "jobs.verification_needed",
      "jobs.job_assigned",
      "jobs.job_dispatched",
      "jobs.cancel_requested",
      "jobs.job_cancelled",
      "field.vehicle_clash_overridden",
      "money.cash_overdue",
      "money.cash_recorded_for_you",
      "money.day_not_closed",
      "money.day_closed",
      "money.day_closed_cash_left",
      "money.give_back",
      "money.driver_cash_over_limit",
      "money.handover_confirmed",
      "messaging.low_rating",
      "customers.free_delivery_ending",
      "loyalty.compensation_waiting",
      "insights.file_ready",
      "earnings.dispute_raised",
      "earnings.dispute_decided",
      "earnings.dispute_closed",
      "earnings.line_corrected",
      "earnings.signer_left",
    ];
    for (const e of events) {
      const { key, vars } = bellText(
        {
          event_key: e,
          params: { job_number: "PD-000001", stars: 2, minutes: 10 },
        },
        formats,
      );
      expect(key).toBe(`messaging.events.${e}`);
      expect(t(key, vars)).not.toBe(key);
    }
  });

  it("shows the pending lead's job number", () => {
    const { key, vars } = bellText(
      {
        event_key: "jobs.pending_lead_waiting",
        params: { job_number: "PD-000123", workspace: "Pharmacy delivery" },
      },
      formats,
    );
    expect(t(key, vars)).toContain("PD-000123");
  });

  it("writes a long wait in hours, not in hundreds of minutes", () => {
    const { key, vars } = bellText(
      { event_key: "jobs.pending_lead_reminder", params: { minutes: 185, job_number: "PD-1" } },
      formats,
    );
    expect(t(key, vars)).toContain("after 3 h 5 min");
  });

  it("a low rating alert names the job and never the stars (review B1)", () => {
    const { key, vars } = bellText(
      {
        event_key: "messaging.low_rating",
        params: { job_number: "PD-000123" },
      },
      formats,
    );
    const text = t(key, vars);
    expect(text).toContain("PD-000123");
    expect(text).not.toMatch(/star/i);
  });

  it("writes money and days as the company does (DL-5724, DL-5726)", () => {
    const say = (event_key: string, params: Record<string, unknown>) => {
      const { key, vars } = bellText({ event_key, params }, formats);
      return t(key, vars).trim();
    };
    const day = { branch: "Main", day: "2026-11-22" };
    expect(say("money.day_closed_cash_left", { ...day, amount: 1250.5 })).toBe(
      "Main closed 22 Nov 2026 while you held ₹1,250.50 in total. Hand it over at the desk.",
    );
    expect(say("money.day_not_closed", day)).toBe("Main was not closed for 22 Nov 2026.");
    const figures = { received: 125000, held: 0, difference: -10, reason: "Coin short" };
    expect(say("money.day_closed", { ...day, ...figures })).toBe(
      "Main closed 22 Nov 2026: received ₹1,25,000.00, still with staff and drivers ₹0.00, difference -₹10.00. Coin short",
    );
    expect(say("money.give_back", { job_number: "PD-1", amount: 300 })).toContain("₹300.00");
  });

  it("says what happened to recurring orders, with the number, the place and the day (DL-6111)", () => {
    const say = (event_key: string, params: Record<string, unknown>) => {
      const { key, vars } = bellText({ event_key, params }, formats);
      return t(key, vars).trim();
    };
    expect(say("jobs.recurring_made", { count: 1, branch: "Main" })).toBe(
      "1 order was made from recurring orders at Main.",
    );
    expect(say("jobs.recurring_missed", { count: 3, branch: "Main" })).toContain(
      "3 recurring orders could not be made at Main.",
    );
    expect(say("jobs.recurring_paused", { why: "no_contact" })).toBe(
      "A recurring order was paused. Open it to see why.",
    );
    expect(say("jobs.recurring_paused_many", { count: 12, branch: "Main" })).toContain(
      "12 recurring orders were paused at Main.",
    );
    expect(say("jobs.recurring_ending", { day: "2027-12-05" })).toBe(
      "A recurring order ends on 5 Dec 2027. Ask the customer whether to go on.",
    );
  });

  it("reminders raise the same large alert as the first notice", () => {
    expect(ALERT_EVENTS.has("jobs.pending_lead_reminder")).toBe(true);
  });

  it("a push shows only an event that is pushed (review N6)", () => {
    expect(PUSH_EVENTS).toContain("jobs.pending_lead_reminder");
    expect(PUSH_EVENTS).not.toContain("jobs.new_job");
  });

  it("a new order is shown by a push only to who chose it (DL-5932)", () => {
    const chosen = "2026-12-26T05:00:00Z";
    expect(pushEventsFor(PUSH_EVENTS, null)).toEqual([...PUSH_EVENTS]);
    expect(pushEventsFor(PUSH_EVENTS, chosen)).toEqual([...PUSH_EVENTS, "jobs.new_job"]);
    // The company's own switches come first: what it switched off stays off, and nothing is doubled.
    expect(pushEventsFor(new Set(["jobs.job_assigned"]), chosen)).toEqual([
      "jobs.job_assigned",
      "jobs.new_job",
    ]);
    expect(pushEventsFor(new Set(["jobs.new_job"]), chosen)).toEqual(["jobs.new_job"]);
  });

  it("on the field screens a notice opens the field page of the same thing (DL-5930)", () => {
    const job = "00000000-0000-4000-8000-000000000001";
    expect(fieldLink({ event_key: "jobs.job_cancelled", link_path: `/jobs/${job}` })).toBe(
      `/field/jobs/${job}`,
    );
    expect(fieldLink({ event_key: "messaging.announcement", link_path: "/announcements" })).toBe(
      "/field/announcements",
    );
    // A manager on a phone: the desk's own notices keep the desk's page.
    expect(fieldLink({ event_key: "jobs.new_job", link_path: `/jobs/${job}` })).toBe(
      `/jobs/${job}`,
    );
    expect(fieldLink({ event_key: "money.cash_overdue", link_path: "/field/cash" })).toBe(
      "/field/cash",
    );
    expect(fieldLink({ event_key: "jobs.new_job", link_path: null })).toBeNull();
  });

  it("a phone alert about an order says its number and nothing of the customer (DL-5931, DL-5932)", () => {
    for (const event_key of ["jobs.new_job", "jobs.callback_due"]) {
      const params = {
        job_number: "PD-000001",
        customer_name: "Asha Example",
        mobile: "+919811100001",
        address: "8 Sample Road",
        amount: "450",
      };
      const { key, vars } = bellText({ event_key, params }, formats);
      const text = t(key, vars);
      expect(text).toContain("PD-000001");
      expect(text).not.toMatch(/Asha|98111|Sample|450|\{/);
    }
  });

  it("an unknown event still reads as a notification", () => {
    const { key } = bellText({ event_key: "jobs.something_new", params: {} }, formats);
    expect(t(key)).not.toBe(key);
    expect(bellText({ event_key: "BAD KEY", params: {} }, formats).key).toBe(
      "messaging.events.fallback",
    );
  });

  it("says how long ago", () => {
    const now = Date.parse("2026-11-23T10:00:00Z");
    expect(agoKey("2026-11-23T09:59:30Z", now)).toEqual({ key: "messaging.bell.justNow", n: 0 });
    expect(agoKey("2026-11-23T09:55:00Z", now)).toEqual({ key: "messaging.bell.minutesAgo", n: 5 });
    expect(agoKey("2026-11-23T07:00:00Z", now)).toEqual({ key: "messaging.bell.hoursAgo", n: 3 });
    expect(agoKey("2026-11-21T10:00:00Z", now)).toEqual({ key: "messaging.bell.daysAgo", n: 2 });
  });
});

describe("errors", () => {
  it("maps the database's reasons to language keys", () => {
    expect(errorKeysFrom({ hint: "already_rated" })).toEqual(["already_rated"]);
    expect(errorKeysFrom({ hint: "something_else", code: "42501" })).toEqual(["not_allowed"]);
    expect(errorKeysFrom(null)).toEqual(["failed"]);
  });
  it("every reason has words", () => {
    const errors = (en as unknown as { messaging: { errors: Record<string, string> } }).messaging
      .errors;
    for (const k of [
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
      "failed",
    ])
      expect(errors[k]).toBeTruthy();
  });
});

describe("the morning briefing's alert", () => {
  const say = (params: Record<string, string | number>) => {
    const { key, vars } = bellText({ event_key: "insights.morning_briefing", params }, formats);
    return t(key, vars);
  };
  const counts = { day: "2026-03-02", completed: 4, late: 1, cancelled: 0, planned: 6 };

  it("says yesterday and today", () => {
    expect(say({ ...counts, variant: "full" })).toBe(
      "Morning briefing, 2 Mar 2026. Yesterday: 4 finished, 1 late, 0 cancelled. Today: 6 planned.",
    );
  });
  it("says a day not closed first", () => {
    expect(say({ ...counts, variant: "not_closed", places: "North, South" })).toMatch(
      /^Morning briefing, 2 Mar 2026\. Day not closed: North, South\. Yesterday: 4 finished/,
    );
  });
  it("says that a day was quiet", () => {
    expect(say({ ...counts, variant: "quiet" })).toContain(
      "No order was finished, late or cancelled yesterday.",
    );
    expect(say({ ...counts, variant: "quiet_not_closed", places: "North" })).toContain(
      "Day not closed: North. No order was finished, late or cancelled yesterday.",
    );
  });
  it("leaves orders out for who may not see them", () => {
    expect(say({ day: "2026-03-02", variant: "open" })).not.toMatch(/finished|planned|closed/);
    expect(say({ day: "2026-03-02", variant: "no_orders" })).not.toMatch(/finished|planned/);
    expect(say({ day: "2026-03-02", variant: "no_orders_not_closed", places: "North" })).toBe(
      "Morning briefing, 2 Mar 2026. Day not closed: North.",
    );
  });
  it("falls back to the plain wording for one it does not know", () => {
    expect(say({ ...counts, variant: "toString" })).toBe(
      "Morning briefing, 2 Mar 2026. Open it to see how things stand.",
    );
  });
});
