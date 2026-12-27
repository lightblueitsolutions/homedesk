import { afterEach, describe, expect, it, vi } from "vitest";

import { NEUTRAL_WORDS } from "@/core/i18n";
import { FALLBACK_REGIONAL, bindFormats } from "@/core/regional/bound";

vi.mock("server-only", () => ({}));
const formats = bindFormats(FALLBACK_REGIONAL);
const rpc = vi.fn();
vi.mock("@/core/auth/supabase", () => ({ serverKeyClient: () => ({ rpc }) }));

afterEach(() => {
  vi.unstubAllEnvs();
  rpc.mockReset();
  vi.resetModules();
});

describe("company alert settings (standard 6.1 §11.3, §11.4)", () => {
  it("starts from the default push list and applies the company's switches", async () => {
    const { settingsFrom } = await import("./server/company-texts");
    const s = settingsFrom(
      [{ event_key: "jobs.new_job", body: "New order {job_number}" }],
      [
        { event_key: "jobs.new_job", is_on: true },
        { event_key: "jobs.job_assigned", is_on: false },
      ],
    );
    expect(s.pushEvents.has("jobs.new_job")).toBe(true);
    expect(s.pushEvents.has("jobs.job_assigned")).toBe(false);
    expect(s.pushEvents.has("jobs.pending_lead_waiting")).toBe(true);
    expect(s.texts.get("jobs.new_job")).toBe("New order {job_number}");
  });

  it("fills the company's text, or gives null for the default", async () => {
    const { companyText } = await import("./server/company-texts");
    const texts = new Map([["jobs.new_job", "New order {job_number} ({x})"]]);
    const own = (event_key: string, params: Record<string, unknown>) =>
      companyText(texts, { event_key, params }, formats, NEUTRAL_WORDS);
    expect(own("jobs.new_job", { job_number: "LS-9" })).toBe("New order LS-9 ()");
    expect(own("jobs.job_assigned", {})).toBeNull();
  });

  it("gives a company text the same length and company words as the default text", async () => {
    const { companyText } = await import("./server/company-texts");
    const texts = new Map([
      ["jobs.pending_lead_reminder", "{job_number} waits {length}"],
      ["access.role_changed", "Your {locs} changed. You are {role}."],
    ]);
    const words = { branch: "Store", branches: "Stores", head: "Store Manager" };
    const own = (event_key: string, params: Record<string, unknown>) =>
      companyText(texts, { event_key, params }, formats, words);
    expect(own("jobs.pending_lead_reminder", { job_number: "LS-9", minutes: 185 })).toBe(
      "LS-9 waits 3 h 5 min",
    );
    expect(own("access.role_changed", { role: "Driver" })).toBe(
      "Your stores changed. You are Driver.",
    );
  });

  it("writes money and the day of a money alert in the company's format", async () => {
    const { companyText } = await import("./server/company-texts");
    const texts = new Map([
      [
        "money.day_closed",
        "{branch}, {day}: {received} in, {held} out, {difference} off. {reason}",
      ],
      ["money.give_back", "Give back {amount} for {job_number}"],
    ]);
    const own = (event_key: string, params: Record<string, unknown>) =>
      companyText(texts, { event_key, params }, formats, NEUTRAL_WORDS);
    const day = { branch: "Main", day: "2026-11-22", received: 1250.5, held: 0, difference: -10 };
    expect(own("money.day_closed", { ...day, reason: "Short" })).toBe(
      `Main, ${formats.day("2026-11-22")}: ${formats.money("1250.5")} in, ${formats.money("0")} out, ${formats.money("-10")} off. Short`,
    );
    expect(own("money.give_back", { job_number: "PD-1", amount: 300 })).toBe(
      `Give back ${formats.money("300")} for PD-1`,
    );
  });
});

describe("alert emails (§11.1, §11.2)", () => {
  it("uses the company's subject and text, else the bell line, with a link into HomeDesk", async () => {
    const { emailFor } = await import("./server/email-alerts");
    const own = emailFor(
      {
        event_key: "jobs.new_job",
        params: { job_number: "LS-7" },
        link_path: "/jobs/1",
        subject: "Order {job_number}",
        body: "Open {job_number} now.",
      },
      "https://app.example.test",
    );
    expect(own.subject).toBe("Order LS-7");
    expect(own.text).toContain("Open LS-7 now.");
    expect(own.text).toContain("https://app.example.test/jobs/1");
    const plain = emailFor(
      {
        event_key: "jobs.new_job",
        params: { job_number: "LS-8" },
        link_path: null,
        subject: null,
        body: null,
      },
      "",
    );
    expect(plain.subject).toContain("LS-8");
    expect(plain.text).toContain("LS-8");
  });

  it("writes in the company's words and formats, with nobody signed in", async () => {
    const { emailFor } = await import("./server/email-alerts");
    const mail = (event_key: string, params: Record<string, unknown>) =>
      emailFor(
        {
          event_key,
          params,
          link_path: "/me",
          subject: null,
          body: null,
          words: { branch: "Store", branches: "Stores", head: "Store Manager" },
          regional: {},
        },
        "",
      );
    expect(mail("access.role_changed", { role: "Driver" }).text).toBe(
      "Your role or stores were changed. Your role is now Driver.",
    );
    expect(mail("jobs.delay_not_dispatched", { job_number: "LS-1", minutes: 185 }).text).toContain(
      "3 h 5 min",
    );
    // No site address set: no half link in the email.
    expect(mail("access.role_changed", { role: "Driver" }).text).not.toContain("/me");
  });

  it("never puts a line break from a value into the subject", async () => {
    const { emailFor } = await import("./server/email-alerts");
    const { subject } = emailFor(
      {
        event_key: "messaging.announcement",
        params: { title: "Hello\r\nBcc: someone@example.test" },
        link_path: null,
        subject: null,
        body: null,
      },
      "",
    );
    expect(subject).not.toMatch(/[\r\n]/);
  });

  it("takes nothing while no email provider is set up", async () => {
    vi.stubEnv("EMAIL_PROVIDER", "none");
    const { deliverDueEmails } = await import("./server/email-alerts");
    expect(await deliverDueEmails("t1")).toBe(0);
    expect(rpc).not.toHaveBeenCalled();
  });

  it("one failed email never stops the others, and each is marked done", async () => {
    vi.stubEnv("EMAIL_PROVIDER", "test-outbox");
    vi.stubEnv("HOMEDESK_TEST_OUTBOX_DIR", "/tmp/hd-test-outbox");
    const row = (id: string, to: string | null) => ({
      outbox_id: id,
      tenant_id: "t1",
      event_key: "jobs.new_job",
      params: { job_number: "LS-1" },
      link_path: null,
      to_email: to,
      subject: null,
      body: null,
    });
    rpc.mockImplementation(async (fn: string) =>
      fn === "notification_email_take_due"
        ? { data: [row("o1", "a@example.test"), row("o2", null)], error: null }
        : { data: null, error: null },
    );
    const { deliverDueEmails } = await import("./server/email-alerts");
    expect(await deliverDueEmails("t1")).toBe(1);
    const done = rpc.mock.calls.filter((c) => c[0] === "notification_email_done").map((c) => c[1]);
    expect(done).toEqual([
      { p_outbox_id: "o1", p_outcome: "sent" },
      { p_outbox_id: "o2", p_outcome: "no_address" },
    ]);
  });

  it("sends a burst a few a second, and puts back what may still go", async () => {
    vi.useFakeTimers();
    try {
      vi.stubEnv("EMAIL_PROVIDER", "zoho-cpaas");
      const sendEmail = vi.fn(async (m: { to: string }) =>
        m.to === "busy@example.test"
          ? { sent: false, reason: "failed", mayRetry: true }
          : m.to === "bad@example.test"
            ? { sent: false, reason: "failed" }
            : { sent: true },
      );
      vi.doMock("@/core/auth/email", () => ({ isEmailConfigured: () => true, sendEmail }));
      const waiting = [
        "busy@example.test",
        "bad@example.test",
        ...Array(8).fill("ok@example.test"),
      ].map((to_email, i) => ({
        outbox_id: `o${i}`,
        tenant_id: "t1",
        event_key: "jobs.new_job",
        params: { job_number: "LS-1" },
        link_path: null,
        to_email,
        subject: null,
        body: null,
      }));
      // Each few are taken just before they go, so a run that stops leaves few behind.
      rpc.mockImplementation(async (fn: string, args: { p_limit: number }) =>
        fn === "notification_email_take_due"
          ? { data: waiting.splice(0, args.p_limit), error: null }
          : { data: null, error: null },
      );
      const { deliverDueEmails } = await import("./server/email-alerts");
      const run = deliverDueEmails("t1");
      await vi.advanceTimersByTimeAsync(500);
      expect(sendEmail).toHaveBeenCalledTimes(4);
      expect(waiting).toHaveLength(6);
      await vi.advanceTimersByTimeAsync(1_000);
      expect(sendEmail).toHaveBeenCalledTimes(8);
      await vi.advanceTimersByTimeAsync(1_000);
      expect(await run).toBe(8);
      expect(sendEmail).toHaveBeenCalledWith(
        expect.anything(),
        expect.objectContaining({ reference: "staff-alert-o0", oneCopy: true }),
      );
      const done = rpc.mock.calls
        .filter((c) => c[0] === "notification_email_done")
        .map((c) => (c[1] as { p_outcome: string }).p_outcome);
      expect(done.slice(0, 3)).toEqual(["later", "failed", "sent"]);
    } finally {
      vi.useRealTimers();
      vi.doUnmock("@/core/auth/email");
    }
  });

  it("push and email run side by side; one failing does not stop the other", async () => {
    vi.doMock("./server/push", () => ({
      deliverDuePushes: async () => {
        throw new Error("down");
      },
    }));
    vi.doMock("./server/email-alerts", () => ({ deliverDueEmails: async () => 2 }));
    const { deliverDueAlerts } = await import("./server/dispatch");
    expect(await deliverDueAlerts("t1")).toEqual({ push: 0, email: 2 });
  });
});

describe("notification settings views (§11.5)", () => {
  it("shows defaults, company switches and texts for both views", async () => {
    vi.doMock("@/modules/sms/server/gateway", () => ({ isSmsConfigured: () => false }));
    const { buildNotificationSettings } = await import("./server/notification-settings");
    const v = buildNotificationSettings(
      [
        { event_key: "jobs.new_job", channel: "email", is_on: true },
        { event_key: "access.two_factor_reset", channel: "email", is_on: false },
      ],
      [{ event_key: "jobs.new_job", channel: "in_app", subject: null, body: "New {job_number}" }],
      { push: true, email: false },
      { push: false, email: false, sms: false },
    );
    const newJob = v.events.find((e) => e.event.key === "jobs.new_job")!;
    expect(newJob.channels.map((c) => [c.channel, c.isOn, c.switchable])).toEqual([
      ["in_app", true, false],
      ["push", false, true],
      ["email", true, true],
    ]);
    // A security notice: its email has no switch, and an old "off" does not count (DL-5871).
    const reset = v.events.find((e) => e.event.key === "access.two_factor_reset")!;
    expect(reset.channels.map((c) => [c.channel, c.isOn, c.switchable, c.isAlways])).toEqual([
      ["in_app", true, false, true],
      ["push", false, true, false],
      ["email", true, false, true],
    ]);
    expect(newJob.channels[0]!.text?.body).toBe("New {job_number}");
    expect(newJob.isNew).toBe(false);
    const email = v.channels.find((c) => c.channel === "email")!;
    expect(email.isOn).toBe(false);
    expect(email.events).toEqual([
      "access.two_factor_required",
      "access.two_factor_reset",
      "access.backup_code_used",
      "jobs.new_job",
    ]);
    const push = v.channels.find((c) => c.channel === "push")!;
    expect(push.events).toContain("jobs.pending_lead_waiting");
    expect(v.channels.find((c) => c.channel === "sms")!.events).toContain("customers.cancel_code");
  });
});
