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

  describe("retry and failure log (standard 6.1 §11.6 point 5)", () => {
    beforeEach(() => {
      process.env.RESEND_API_KEY = "re_test_dummy";
      process.env.EMAIL_FROM = "HomeDesk <no-reply@example.invalid>";
    });

    it("tries once more after a fault on Resend's side, and succeeds", async () => {
      const fetchMock = vi
        .fn()
        .mockResolvedValueOnce(new Response("{}", { status: 503 }))
        .mockResolvedValueOnce(new Response("{}", { status: 200 }));
      vi.stubGlobal("fetch", fetchMock);
      expect(await sendEmail(msg)).toEqual({ sent: true });
      expect(fetchMock).toHaveBeenCalledTimes(2);
      // The same one-time key on both tries, so Resend never sends it twice.
      const k1 = fetchMock.mock.calls[0]![1].headers["Idempotency-Key"];
      const k2 = fetchMock.mock.calls[1]![1].headers["Idempotency-Key"];
      expect(k1).toMatch(/^[0-9a-f-]{36}$/);
      expect(k2).toBe(k1);
    });

    it("uses the caller's one-time key when given, and a new one per email otherwise", async () => {
      const fetchMock = vi.fn().mockResolvedValue(new Response("{}", { status: 200 }));
      vi.stubGlobal("fetch", fetchMock);
      await sendEmail(msg, { idempotencyKey: "supabase-hook:msg_1:0" });
      await sendEmail(msg);
      await sendEmail(msg);
      const keys = fetchMock.mock.calls.map((c) => c[1].headers["Idempotency-Key"]);
      expect(keys[0]).toBe("supabase-hook:msg_1:0");
      expect(keys[1]).not.toBe(keys[2]);
    });

    it("tries exactly once more when there is no answer, then logs without the address or text", async () => {
      const log = vi.spyOn(console, "error").mockImplementation(() => undefined);
      const fetchMock = vi.fn().mockRejectedValue(new Error("timeout"));
      vi.stubGlobal("fetch", fetchMock);
      expect(await sendEmail(msg, { kind: "sign_in_code" })).toEqual({
        sent: false,
        reason: "failed",
      });
      expect(fetchMock).toHaveBeenCalledTimes(2);
      expect(log).toHaveBeenCalledTimes(1);
      const line = String(log.mock.calls[0]![0]);
      expect(JSON.parse(line)).toEqual({
        event: "email.send_failed",
        kind: "sign_in_code",
        status: "no_answer",
      });
      expect(line).not.toContain(msg.to);
      expect(line).not.toContain("123456");
      log.mockRestore();
    });

    it("does not try again when Resend refuses the email itself", async () => {
      const log = vi.spyOn(console, "error").mockImplementation(() => undefined);
      const fetchMock = vi.fn().mockResolvedValue(new Response("{}", { status: 422 }));
      vi.stubGlobal("fetch", fetchMock);
      expect(await sendEmail(msg)).toEqual({ sent: false, reason: "failed" });
      expect(fetchMock).toHaveBeenCalledTimes(1);
      expect(JSON.parse(String(log.mock.calls[0]![0])).status).toBe(422);
      log.mockRestore();
    });

    it("never puts an odd kind word into the log", async () => {
      const log = vi.spyOn(console, "error").mockImplementation(() => undefined);
      vi.stubGlobal("fetch", vi.fn().mockResolvedValue(new Response("{}", { status: 400 })));
      await sendEmail(msg, { kind: "person@example.invalid" });
      expect(JSON.parse(String(log.mock.calls[0]![0])).kind).toBe("email");
      log.mockRestore();
    });
  });
});
