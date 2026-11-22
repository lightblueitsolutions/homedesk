import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";

vi.mock("server-only", () => ({}));
const { isEmailConfigured, sendEmail } = await import("@/core/auth/email");

const msg = { to: "person@example.invalid", subject: "Code", text: "Your code is 123456." };
const KEYS = [
  "EMAIL_PROVIDER",
  "RESEND_API_KEY",
  "EMAIL_FROM",
  "HOMEDESK_TEST_OUTBOX_DIR",
  "VERCEL_ENV",
];

describe("email (Resend, DL-029)", () => {
  const saved: Record<string, string | undefined> = {};
  beforeEach(() => {
    for (const k of KEYS) {
      saved[k] = process.env[k];
      delete process.env[k];
    }
  });
  afterEach(() => {
    for (const k of KEYS) {
      if (saved[k] === undefined) delete process.env[k];
      else process.env[k] = saved[k];
    }
    vi.unstubAllGlobals();
  });

  it("sends nothing and calls nobody while no key is set", async () => {
    const fetchMock = vi.fn();
    vi.stubGlobal("fetch", fetchMock);
    expect(isEmailConfigured()).toBe(false);
    expect(await sendEmail(msg)).toEqual({ sent: false, reason: "not_configured" });
    expect(fetchMock).not.toHaveBeenCalled();
  });

  it("needs both the key and the sender address", async () => {
    process.env.RESEND_API_KEY = "re_test_dummy";
    const fetchMock = vi.fn();
    vi.stubGlobal("fetch", fetchMock);
    expect(isEmailConfigured()).toBe(false);
    expect((await sendEmail(msg)).sent).toBe(false);
    expect(fetchMock).not.toHaveBeenCalled();
  });

  it("uses Resend once the key and sender exist", async () => {
    process.env.RESEND_API_KEY = "re_test_dummy";
    process.env.EMAIL_FROM = "HomeDesk <no-reply@example.invalid>";
    const fetchMock = vi.fn().mockResolvedValue(new Response("{}", { status: 200 }));
    vi.stubGlobal("fetch", fetchMock);
    expect(isEmailConfigured()).toBe(true);
    expect(await sendEmail(msg)).toEqual({ sent: true });
    const [url, init] = fetchMock.mock.calls[0]!;
    expect(url).toBe("https://api.resend.com/emails");
    expect(init.headers.Authorization).toBe("Bearer re_test_dummy");
    expect(JSON.parse(init.body)).toEqual({
      from: process.env.EMAIL_FROM,
      to: [msg.to],
      subject: msg.subject,
      text: msg.text,
    });
  });

  it("reports a refused or failed send without throwing", async () => {
    process.env.RESEND_API_KEY = "re_test_dummy";
    process.env.EMAIL_FROM = "no-reply@example.invalid";
    vi.stubGlobal("fetch", vi.fn().mockResolvedValue(new Response("{}", { status: 403 })));
    expect(await sendEmail(msg)).toEqual({ sent: false, reason: "failed" });
    vi.stubGlobal("fetch", vi.fn().mockRejectedValue(new Error("network")));
    expect(await sendEmail(msg)).toEqual({ sent: false, reason: "failed" });
  });

  it("EMAIL_PROVIDER=none switches sending off even with a key", async () => {
    process.env.EMAIL_PROVIDER = "none";
    process.env.RESEND_API_KEY = "re_test_dummy";
    process.env.EMAIL_FROM = "no-reply@example.invalid";
    const fetchMock = vi.fn();
    vi.stubGlobal("fetch", fetchMock);
    expect(isEmailConfigured()).toBe(false);
    expect((await sendEmail(msg)).sent).toBe(false);
    expect(fetchMock).not.toHaveBeenCalled();
  });

  it("the test outbox is refused on the production deployment", async () => {
    process.env.EMAIL_PROVIDER = "test-outbox";
    process.env.HOMEDESK_TEST_OUTBOX_DIR = "/tmp/never-used";
    process.env.VERCEL_ENV = "production";
    expect(await sendEmail(msg)).toEqual({ sent: false, reason: "not_configured" });
  });
});
