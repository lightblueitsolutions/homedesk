import { afterEach, describe, expect, it, vi } from "vitest";

vi.mock("server-only", () => ({}));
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
    expect(companyText(texts, { event_key: "jobs.new_job", params: { job_number: "LS-9" } })).toBe(
      "New order LS-9 ()",
    );
    expect(companyText(texts, { event_key: "jobs.job_assigned", params: {} })).toBeNull();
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
        to_name: "A",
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
        to_name: "A",
        subject: null,
        body: null,
      },
      "",
    );
    expect(plain.subject).toContain("LS-8");
    expect(plain.text).toContain("LS-8");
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
      to_name: "A",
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
      [{ event_key: "jobs.new_job", channel: "email", is_on: true }],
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
    expect(newJob.channels[0]!.text?.body).toBe("New {job_number}");
    expect(newJob.isNew).toBe(false);
    const email = v.channels.find((c) => c.channel === "email")!;
    expect(email.isOn).toBe(false);
    expect(email.events).toEqual(["jobs.new_job"]);
    const push = v.channels.find((c) => c.channel === "push")!;
    expect(push.events).toContain("jobs.pending_lead_waiting");
    expect(v.channels.find((c) => c.channel === "sms")!.events).toContain("customers.cancel_code");
  });
});
