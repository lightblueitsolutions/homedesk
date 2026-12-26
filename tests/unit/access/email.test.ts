import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";

vi.mock("server-only", () => ({}));
const { isEmailConfigured, sendEmail } = await import("@/core/auth/email");

const msg = { to: "person@example.invalid", subject: "Code", text: "Your code is 123456." };
const KEYS = [
  "EMAIL_PROVIDER",
  "ZOHO_CPAAS_API_KEY",
  "EMAIL_FROM",
  "HOMEDESK_TEST_OUTBOX_DIR",
  "VERCEL_ENV",
];

describe("email (Zoho CPaaS, DL-6500)", () => {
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
    process.env.ZOHO_CPAAS_API_KEY = "zoho_test_dummy";
    const fetchMock = vi.fn();
    vi.stubGlobal("fetch", fetchMock);
    expect(isEmailConfigured()).toBe(false);
    expect((await sendEmail(msg)).sent).toBe(false);
    expect(fetchMock).not.toHaveBeenCalled();
  });

  it("uses Zoho CPaaS once the key and sender exist", async () => {
    process.env.ZOHO_CPAAS_API_KEY = "zoho_test_dummy";
    process.env.EMAIL_FROM = "HomeDesk <no-reply@example.invalid>";
    const fetchMock = vi.fn().mockResolvedValue(new Response("{}", { status: 200 }));
    vi.stubGlobal("fetch", fetchMock);
    expect(isEmailConfigured()).toBe(true);
    expect(await sendEmail(msg)).toEqual({ sent: true });
    const [url, init] = fetchMock.mock.calls[0]!;
    expect(url).toBe("https://cpaas.zoho.in/v1.1/email");
    expect(init.headers.Authorization).toBe("Zoho-enczapikey zoho_test_dummy");
    expect(JSON.parse(init.body)).toEqual({
      from: { address: "no-reply@example.invalid", name: "HomeDesk" },
      to: [{ email_address: { address: msg.to } }],
      subject: msg.subject,
      textbody: msg.text,
      track_clicks: false,
      track_opens: false,
    });
  });

  it.each([
    ["HomeDesk - Notifications <no-reply@example.invalid>", "HomeDesk - Notifications"],
    ['"HomeDesk, India" <no-reply@example.invalid>', "HomeDesk, India"],
    ["<no-reply@example.invalid>", undefined],
    ["no-reply@example.invalid", undefined],
  ])("reads the sender %s", async (from, name) => {
    process.env.ZOHO_CPAAS_API_KEY = "zoho_test_dummy";
    process.env.EMAIL_FROM = from;
    const fetchMock = vi.fn().mockResolvedValue(new Response("{}", { status: 201 }));
    vi.stubGlobal("fetch", fetchMock);
    expect((await sendEmail(msg)).sent).toBe(true);
    expect(JSON.parse(fetchMock.mock.calls[0]![1].body).from).toEqual({
      address: "no-reply@example.invalid",
      ...(name ? { name } : {}),
    });
  });

  it.each(["HomeDesk", '"HomeDesk <no-reply@example.invalid>"', "<no-reply@example.invalid>;"])(
    "an unreadable sender (%s) fails every send, and never counts as 'not set up'",
    async (from) => {
      // "Not set up" would let people whose second step is an email code in without it (DL-3125).
      const log = vi.spyOn(console, "error").mockImplementation(() => undefined);
      process.env.ZOHO_CPAAS_API_KEY = "zoho_test_dummy";
      process.env.EMAIL_FROM = from;
      const fetchMock = vi.fn();
      vi.stubGlobal("fetch", fetchMock);
      expect(isEmailConfigured()).toBe(true);
      expect(await sendEmail(msg)).toEqual({ sent: false, reason: "failed" });
      expect(fetchMock).not.toHaveBeenCalled();
      expect(JSON.parse(String(log.mock.calls[0]![0])).status).toBe("bad_sender");
      log.mockRestore();
    },
  );

  it("a key pasted with Zoho's own first word works too", async () => {
    process.env.ZOHO_CPAAS_API_KEY = " Zoho-enczapikey zoho_test_dummy\n";
    process.env.EMAIL_FROM = "no-reply@example.invalid";
    const fetchMock = vi.fn().mockResolvedValue(new Response("{}", { status: 201 }));
    vi.stubGlobal("fetch", fetchMock);
    await sendEmail(msg);
    expect(fetchMock.mock.calls[0]![1].headers.Authorization).toBe(
      "Zoho-enczapikey zoho_test_dummy",
    );
  });

  it("a Resend key left behind sends nothing", async () => {
    vi.stubEnv("RESEND_API_KEY", "re_test_dummy");
    process.env.EMAIL_FROM = "no-reply@example.invalid";
    const fetchMock = vi.fn();
    vi.stubGlobal("fetch", fetchMock);
    expect(await sendEmail(msg)).toEqual({ sent: false, reason: "not_configured" });
    expect(fetchMock).not.toHaveBeenCalled();
    vi.unstubAllEnvs();
  });

  it("reports a refused or failed send without throwing", async () => {
    process.env.ZOHO_CPAAS_API_KEY = "zoho_test_dummy";
    process.env.EMAIL_FROM = "no-reply@example.invalid";
    vi.stubGlobal("fetch", vi.fn().mockResolvedValue(new Response("{}", { status: 403 })));
    expect(await sendEmail(msg)).toEqual({ sent: false, reason: "failed" });
    // Refused for now: it may go later. Silence: it may have gone, so nobody sends it again.
    vi.stubGlobal(
      "fetch",
      vi.fn(async () => new Response("{}", { status: 503 })),
    );
    expect(await sendEmail(msg)).toEqual({ sent: false, reason: "failed", mayRetry: true });
    vi.stubGlobal("fetch", vi.fn().mockRejectedValue(new Error("network")));
    expect(await sendEmail(msg)).toEqual({ sent: false, reason: "failed" });
  });

  it.each<[string, (number | null)[], number, boolean]>([
    ["no answer", [null], 1, false],
    ["a fault that does not say", [504], 1, false],
    ["refused for now, then no answer", [429, null], 2, false],
    ["refused for now twice", [429, 503], 2, true],
    ["refused for good", [400], 1, false],
  ])("one copy at most: %s", async (_name, answers, tries, mayRetry) => {
    process.env.ZOHO_CPAAS_API_KEY = "zoho_test_dummy";
    process.env.EMAIL_FROM = "no-reply@example.invalid";
    const log = vi.spyOn(console, "error").mockImplementation(() => undefined);
    const fetchMock = vi.fn(async () => {
      const status = answers[fetchMock.mock.calls.length - 1];
      if (status === undefined) return new Response("{}", { status: 201 });
      if (status === null) throw new Error("timeout");
      return new Response("{}", { status });
    });
    vi.stubGlobal("fetch", fetchMock);
    const res = await sendEmail(msg, { oneCopy: true });
    expect(res).toEqual({ sent: false, reason: "failed", ...(mayRetry ? { mayRetry } : {}) });
    expect(fetchMock).toHaveBeenCalledTimes(tries);
    log.mockRestore();
  });

  it("a sign-in code's second try after silence never comes back as 'may go later'", async () => {
    process.env.ZOHO_CPAAS_API_KEY = "zoho_test_dummy";
    process.env.EMAIL_FROM = "no-reply@example.invalid";
    const log = vi.spyOn(console, "error").mockImplementation(() => undefined);
    const fetchMock = vi
      .fn()
      .mockRejectedValueOnce(new Error("timeout"))
      .mockResolvedValueOnce(new Response("{}", { status: 429 }));
    vi.stubGlobal("fetch", fetchMock);
    expect(await sendEmail(msg)).toEqual({ sent: false, reason: "failed" });
    expect(fetchMock).toHaveBeenCalledTimes(2);
    log.mockRestore();
  });

  it("EMAIL_PROVIDER=none switches sending off even with a key", async () => {
    process.env.EMAIL_PROVIDER = "none";
    process.env.ZOHO_CPAAS_API_KEY = "zoho_test_dummy";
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
      process.env.ZOHO_CPAAS_API_KEY = "zoho_test_dummy";
      process.env.EMAIL_FROM = "HomeDesk <no-reply@example.invalid>";
    });

    it("tries once more after a fault on Zoho's side, and succeeds", async () => {
      const fetchMock = vi
        .fn()
        .mockResolvedValueOnce(new Response("{}", { status: 503 }))
        .mockResolvedValueOnce(new Response("{}", { status: 200 }));
      vi.stubGlobal("fetch", fetchMock);
      expect(await sendEmail(msg)).toEqual({ sent: true });
      expect(fetchMock).toHaveBeenCalledTimes(2);
      // The same email both times, so a copy that does arrive twice holds the same code.
      expect(fetchMock.mock.calls[1]![1].body).toBe(fetchMock.mock.calls[0]![1].body);
    });

    it("logs Zoho's error codes, and nothing else of its answer", async () => {
      const log = vi.spyOn(console, "error").mockImplementation(() => undefined);
      const answer = JSON.stringify({
        error: {
          code: "TM_4001",
          details: [{ code: "SM_111", target_value: msg.to, message: "Sender not verified" }],
          message: "Access Denied",
        },
      });
      vi.stubGlobal("fetch", vi.fn().mockResolvedValue(new Response(answer, { status: 403 })));
      await sendEmail(msg, { kind: "sign_in_code" });
      const line = String(log.mock.calls[0]![0]);
      expect(JSON.parse(line)).toEqual({
        event: "email.send_failed",
        kind: "sign_in_code",
        status: 403,
        code: "TM_4001/SM_111",
      });
      expect(line).not.toContain(msg.to);
      log.mockRestore();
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

    it("does not try again when Zoho refuses the email itself", async () => {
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
