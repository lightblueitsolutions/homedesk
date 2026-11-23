import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";

const rpc = vi.fn(async () => ({ data: null, error: null }));
vi.mock("server-only", () => ({}));
vi.mock("@/core/auth/supabase", () => ({ serverKeyClient: () => ({ rpc }) }));

const { deliverQueuedSms } = await import("./deliver");
const { isSmsConfigured, smsProvider } = await import("./gateway");

const queued = {
  sms_log_id: "log-1",
  repeat: false,
  to: "919876543210",
  text: "Your code is 123456",
  dlt_template_id: "1107000000000000001",
};

beforeEach(() => {
  rpc.mockClear();
  vi.unstubAllEnvs();
  vi.stubEnv("SMS_PROVIDER", "");
  vi.stubEnv("MSG91_AUTH_KEY", "");
  vi.stubEnv("SMS_SENDER_ID", "");
});
afterEach(() => {
  vi.unstubAllEnvs();
  vi.unstubAllGlobals();
});

describe("SMS delivery", () => {
  it("sends nothing and returns the credits when no provider is set", async () => {
    expect(smsProvider()).toBe("none");
    expect(isSmsConfigured()).toBe(false);
    const r = await deliverQueuedSms(queued);
    expect(r).toEqual({ sent: false, provider: "none", reason: "provider_not_configured" });
    expect(rpc).toHaveBeenCalledWith("sms_record_result", {
      p_sms_log_id: "log-1",
      p_sent: false,
      p_provider: "none",
      p_provider_message_id: null,
      p_failure_code: "provider_not_configured",
    });
  });

  it("does nothing for a repeated request", async () => {
    expect(await deliverQueuedSms({ sms_log_id: "log-1", repeat: true })).toBeNull();
    expect(rpc).not.toHaveBeenCalled();
  });

  it("records a message the gateway accepted", async () => {
    vi.stubEnv("MSG91_AUTH_KEY", "k");
    vi.stubEnv("SMS_SENDER_ID", "HMDESK");
    const fetchMock = vi.fn(
      async () => new Response(JSON.stringify({ type: "success", message: "m1" })),
    );
    vi.stubGlobal("fetch", fetchMock);
    expect(await deliverQueuedSms(queued)).toEqual({
      sent: true,
      provider: "msg91",
      messageId: "m1",
    });
    const body = JSON.parse(
      (fetchMock.mock.calls[0] as unknown as [string, RequestInit])[1].body as string,
    );
    expect(body).toMatchObject({ sender: "HMDESK", DLT_TE_ID: "1107000000000000001" });
    expect(rpc).toHaveBeenCalledWith(
      "sms_record_result",
      expect.objectContaining({ p_sent: true }),
    );
  });

  it("treats a refusal or a network failure as not sent", async () => {
    vi.stubEnv("SMS_PROVIDER", "msg91");
    vi.stubEnv("MSG91_AUTH_KEY", "k");
    vi.stubEnv("SMS_SENDER_ID", "HMDESK");
    vi.stubGlobal(
      "fetch",
      vi.fn(async () => new Response("no", { status: 401 })),
    );
    expect((await deliverQueuedSms(queued))?.sent).toBe(false);
    vi.stubGlobal(
      "fetch",
      vi.fn(async () => {
        throw new Error("down");
      }),
    );
    expect(await deliverQueuedSms(queued)).toEqual({
      sent: false,
      provider: "msg91",
      reason: "gateway_unreachable",
    });
  });

  it("never uses the test outbox on production", () => {
    vi.stubEnv("SMS_PROVIDER", "test-outbox");
    vi.stubEnv("VERCEL_ENV", "production");
    expect(isSmsConfigured()).toBe(false);
  });
});

describe("SMS from a door's answer", () => {
  it("sends it and hands back the answer without the number, text or DLT id", async () => {
    const { deliverAndStrip } = await import("./deliver");
    const r = await deliverAndStrip({ ...queued, otp_id: "otp-1" });
    expect(r.sms).toEqual({ sent: false, provider: "none", reason: "provider_not_configured" });
    expect(r.answer).toEqual({ sms_log_id: "log-1", repeat: false, otp_id: "otp-1" });
    expect(JSON.stringify(r.answer)).not.toContain("123456");
  });

  it("tries recording the gateway's answer once more when the first call fails", async () => {
    rpc.mockResolvedValueOnce({ data: null, error: { message: "down" } } as never);
    await deliverQueuedSms(queued);
    expect(rpc).toHaveBeenCalledTimes(2);
  });
});

describe("Can SMS be sent", () => {
  it("says no to every kind while the gateway is not set up", async () => {
    const { smsAvailable } = await import("./status");
    const db = {
      rpc: vi.fn(async () => ({
        data: { has_credits: true, events: { otp_points_redeem: true } },
        error: null,
      })),
    };
    expect(await smsAvailable(db as never)).toEqual({ hasCredits: false, events: {} });
    expect(db.rpc).not.toHaveBeenCalled();
  });

  it("passes on the database's answer once the gateway is set up", async () => {
    vi.stubEnv("MSG91_AUTH_KEY", "k");
    vi.stubEnv("SMS_SENDER_ID", "HMDESK");
    const { smsAvailable } = await import("./status");
    const db = {
      rpc: vi.fn(async () => ({
        data: { has_credits: true, events: { otp_points_redeem: true, rating_link: false } },
        error: null,
      })),
    };
    expect(await smsAvailable(db as never)).toEqual({
      hasCredits: true,
      events: { otp_points_redeem: true, rating_link: false },
    });
  });
});
