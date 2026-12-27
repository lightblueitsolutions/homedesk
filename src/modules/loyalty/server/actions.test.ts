import { keyed } from "@/core/idempotency/keyed";
import { beforeEach, describe, expect, it, vi } from "vitest";

type Rpc = (
  fn: string,
  args: Record<string, unknown>,
) => Promise<{ data: unknown; error: unknown }>;
const rpc = vi.fn<Rpc>(async () => ({ data: { ok: true, data: {} }, error: null }));
const deliver = vi.fn(async () => ({ sent: true, provider: "test", messageId: null }) as unknown);
let signedIn = true;
let smsOn = true;

vi.mock("server-only", () => ({}));
vi.mock("next/headers", () => ({ headers: async () => new Headers() }));
vi.mock("@/core/auth/access", () => ({
  getAccess: async () => (signedIn ? { kind: "staff", tenantId: "t1" } : null),
}));
vi.mock("@/core/auth/request", () => ({ visitorIp: () => "198.18.0.1" }));
vi.mock("@/core/auth/sign-in", () => ({ currentSessionId: async () => "session" }));
const jobRead = { data: { customer_id: "c1" } as unknown, error: null };
const userDb = {
  from: () => ({ select: () => ({ eq: () => ({ maybeSingle: async () => jobRead }) }) }),
};
vi.mock("@/core/auth/supabase", () => ({
  serverKeyClient: () => ({ rpc }),
  userClient: async () => userDb,
}));
vi.mock("@/modules/sms/server/deliver", () => ({
  deliverAndStrip: async (a: Record<string, unknown>) => {
    const sms = await deliver();
    const answer = { ...a };
    delete answer.to;
    delete answer.text;
    delete answer.dlt_template_id;
    return { sms, answer };
  },
}));
vi.mock("@/modules/sms/server/status", () => ({
  smsAvailable: async () => ({ hasCredits: smsOn, events: { otp_points_redeem: smsOn } }),
}));

const {
  correctPoints,
  givePointsBack,
  noteExpiryReminder,
  redeemPoints,
  saveLoyaltySettings,
  sendPointsCode,
} = await import("./actions");

const J = "a1b00000-0000-4000-8000-000000000001";
const K = "a1b00000-0000-4000-8000-000000000002";
const O = "a1b00000-0000-4000-8000-000000000003";
const lastArgs = () => (rpc.mock.calls.at(-1) as unknown as [string, Record<string, unknown>])[1];

beforeEach(() => {
  rpc.mockClear();
  deliver.mockClear();
  signedIn = true;
  smsOn = true;
});

describe("loyalty points server actions", () => {
  it("sends a code, hands the SMS to the gateway and never returns its text", async () => {
    rpc.mockResolvedValueOnce({
      data: {
        ok: true,
        data: { sms_log_id: "l", repeat: false, to: "91", text: "Code 123456", otp_id: O },
      },
      error: null,
    });
    const r = await sendPointsCode({ jobId: J, requestKey: K });
    expect(r).toEqual({ ok: true, data: { otpId: O } });
    expect(JSON.stringify(r)).not.toContain("123456");
    expect(deliver).toHaveBeenCalledOnce();
    expect(lastArgs().p_action).toBe("send_code");
  });

  it("says when the gateway did not send the code", async () => {
    rpc.mockResolvedValueOnce({ data: { ok: true, data: { otp_id: O } }, error: null });
    deliver.mockResolvedValueOnce({ sent: false, provider: "none", reason: "x" });
    expect(await sendPointsCode({ jobId: J, requestKey: K })).toEqual({
      ok: false,
      errors: ["points_sms_not_sent"],
    });
  });

  it("notes that a customer was reminded of points about to end (DL-6418)", async () => {
    expect(await noteExpiryReminder({ customerId: J, requestKey: K })).toEqual({
      ok: true,
      data: {},
    });
    expect(lastArgs()).toMatchObject({
      p_action: "note_reminder",
      p_args: { customer_id: J, request_key: K },
    });
    rpc.mockClear();
    expect(await noteExpiryReminder({ customerId: "x", requestKey: K })).toEqual({
      ok: false,
      errors: ["value_invalid"],
    });
    expect(rpc).not.toHaveBeenCalled();
  });

  it("does not offer a code while SMS cannot be sent", async () => {
    smsOn = false;
    expect(await sendPointsCode({ jobId: J, requestKey: K })).toEqual({
      ok: false,
      errors: ["points_sms_unavailable"],
    });
    expect(rpc).not.toHaveBeenCalled();
    await redeemPoints({ jobId: J, points: "4", requestKey: K });
    expect(lastArgs().p_args).toMatchObject({ no_sms: true });
  });

  it("checks the code in its own call first, and maps a wrong code to its key", async () => {
    rpc.mockResolvedValueOnce({ data: "wrong", error: null });
    expect(
      await redeemPoints({ jobId: J, points: "40", requestKey: K, otpId: O, code: "111111" }),
    ).toEqual({ ok: false, errors: ["points_code_wrong"] });
    expect(rpc).toHaveBeenCalledOnce();
    expect(rpc.mock.calls[0]).toEqual([
      "sms_otp_verify",
      {
        p_tenant_id: "t1",
        p_otp_id: O,
        p_purpose: "points_redeem",
        p_code: "111111",
        p_customer_id: "c1",
        p_job_id: J,
      },
    ]);
    rpc.mockResolvedValueOnce({ data: "ok", error: null });
    rpc.mockResolvedValueOnce({
      data: { ok: true, data: { id: "p", points: 40, left: 30 } },
      error: null,
    });
    expect(
      (await redeemPoints({ jobId: J, points: "40", requestKey: K, otpId: O, code: "123456" })).ok,
    ).toBe(true);
    expect(lastArgs().p_args).toEqual({ job_id: J, points: "40", request_key: K, otp_id: O });
    rpc.mockResolvedValueOnce({ data: "ok", error: null });
    rpc.mockResolvedValueOnce({ data: null, error: { hint: "otp_used", code: "P0001" } });
    expect(
      await redeemPoints({ jobId: J, points: "40", requestKey: K, otpId: O, code: "123456" }),
    ).toEqual({ ok: false, errors: ["points_code_used"] });
  });

  // The answer of the first press was lost: its code is used by now, and only the database knows
  // whether that was this very press (DL-6225).
  it("asks the database about a used code, with the same key", async () => {
    rpc.mockResolvedValueOnce({ data: "used", error: null });
    rpc.mockResolvedValueOnce({
      data: { ok: true, data: { id: "p", repeated: true } },
      error: null,
    });
    expect(
      (await redeemPoints({ jobId: J, points: "40", requestKey: K, otpId: O, code: "123456" })).ok,
    ).toBe(true);
    expect(lastArgs().p_args).toEqual({ job_id: J, points: "40", request_key: K, otp_id: O });
  });

  it("refuses bad input before the database", async () => {
    expect((await redeemPoints({ jobId: "x", points: "4", requestKey: K })).ok).toBe(false);
    expect(await redeemPoints({ jobId: J, points: "0", requestKey: K })).toEqual({
      ok: false,
      errors: ["amount_invalid"],
    });
    expect(
      await redeemPoints({ jobId: J, points: "4", requestKey: K, otpId: O, code: "12" }),
    ).toEqual({
      ok: false,
      errors: ["points_code_invalid"],
    });
    expect(await givePointsBack({ paymentId: J, points: "4", reason: " ", requestKey: K })).toEqual(
      { ok: false, errors: ["reason_required"] },
    );
    expect(
      (
        await correctPoints({
          customerId: J,
          direction: "up",
          points: "4",
          reason: "x",
          requestKey: K,
        })
      ).ok,
    ).toBe(false);
    expect(
      await keyed(
        saveLoyaltySettings,
        "test",
      )({
        isLoyaltyOn: true,
        earnPercent: "101",
        noEarnWorkspaceIds: [],
        isEarnOnPayLater: true,
        neverExpires: false,
        expiryMonths: "12",
        isVoucherWithPoints: false,
        minRedeemPoints: "0",
      }),
    ).toEqual({ ok: false, errors: ["earn_percent_invalid"] });
    expect(rpc).not.toHaveBeenCalled();
  });

  it("saves settings with Never as no months", async () => {
    await keyed(
      saveLoyaltySettings,
      "test",
    )({
      isLoyaltyOn: true,
      earnPercent: "2.5",
      noEarnWorkspaceIds: [J],
      isEarnOnPayLater: false,
      neverExpires: true,
      expiryMonths: "",
      isVoucherWithPoints: false,
      minRedeemPoints: "0",
    });
    expect(lastArgs().p_args).toEqual({
      is_loyalty_on: true,
      earn_percent: "2.5",
      no_earn_workspace_ids: [J],
      is_earn_on_pay_later: false,
      expiry_months: null,
      is_voucher_with_points: false,
      min_redeem_points: "0",
    });
  });

  it("refuses when nobody is signed in and maps refusals", async () => {
    signedIn = false;
    expect(
      await correctPoints({
        customerId: J,
        direction: "plus",
        points: "4",
        reason: "x",
        requestKey: K,
      }),
    ).toEqual({
      ok: false,
      errors: ["not_signed_in"],
    });
    signedIn = true;
    rpc.mockResolvedValueOnce({
      data: null,
      error: { hint: "points_need_manager", code: "42501" },
    });
    expect(await redeemPoints({ jobId: J, points: "4", requestKey: K })).toEqual({
      ok: false,
      errors: ["points_need_manager"],
    });
  });
});
