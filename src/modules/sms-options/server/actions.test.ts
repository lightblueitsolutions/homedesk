import { keyed } from "@/core/idempotency/keyed";
import { beforeEach, describe, expect, it, vi } from "vitest";

// Review S1 (PR 76): the code to a new number may be skipped only when the SMS gateway itself is not
// set up. Any other "cannot send" answer (a failed read, no credits) is left to the database door,
// which refuses while a code is needed.

const rpc = vi.fn(async (): Promise<{ data: unknown; error: null }> => ({
  data: { ok: true, data: { changed: true } },
  error: null,
}));
let configured = true;
let available = false;

vi.mock("server-only", () => ({}));
vi.mock("next/headers", () => ({ headers: async () => new Headers() }));
vi.mock("@/core/auth/access", () => ({
  getAccess: async () => ({ kind: "staff", tenantId: "t", isOwner: false }),
}));
vi.mock("@/core/auth/request", () => ({ visitorIp: () => "198.18.0.1" }));
vi.mock("@/core/auth/sign-in", () => ({ currentSessionId: async () => "session" }));
vi.mock("@/core/auth/supabase", () => ({
  serverKeyClient: () => ({ rpc }),
  userClient: async () => ({
    from: () => ({
      select: () => ({
        eq: () => ({ maybeSingle: async () => ({ data: { customer_id: C } }) }),
      }),
    }),
  }),
}));
vi.mock("@/modules/sms/server/gateway", () => ({ isSmsConfigured: () => configured }));
vi.mock("@/modules/sms/server/status", () => ({
  smsAvailable: async () => ({ events: { otp_mobile_change: available } }),
}));
vi.mock("@/modules/sms/server/deliver", () => ({ deliverAndStrip: vi.fn() }));

const { cancelWithCode, changeMobile } = await import("./actions");

const C = "a1b00000-0000-4000-8000-000000000001";
const O = "a1b00000-0000-4000-8000-000000000002";
const input = { customerId: C, newMobile: "9876543210", reason: "New phone" };
const doorArgs = () =>
  (rpc.mock.calls.at(-1) as unknown as [string, { p_args: Record<string, unknown> }])[1].p_args;

beforeEach(() => {
  rpc.mockClear();
  configured = true;
  available = false;
});

describe("changeMobile without a code", () => {
  it("never asks the door to skip the code when the gateway is set up, even if the SMS check says no", async () => {
    await keyed(changeMobile, "test")(input);
    expect(doorArgs()).toEqual({ customer_id: C, new_mobile: "9876543210", reason: "New phone" });
    expect(doorArgs().no_sms).toBeUndefined();
  });

  it("tells the door no SMS can be sent only when the gateway is not set up", async () => {
    configured = false;
    await keyed(changeMobile, "test")(input);
    expect(doorArgs().no_sms).toBe(true);
  });
});

// The answer of the first press was lost: its code is used by now, and only the database knows whether
// that was this very press, by its key (DL-6225). Any other answer about a code ends it here.
describe("a code that was used already", () => {
  const cancel = { jobId: C, otpId: O, categoryId: C, code: "123456" };
  const change = { ...input, otpId: O, code: "123456" };

  it.each([
    ["cancelling", () => keyed(cancelWithCode, "test")(cancel)],
    ["a new mobile", () => keyed(changeMobile, "test")(change)],
  ])("goes on to the database for %s", async (_what, press) => {
    rpc.mockResolvedValueOnce({ data: "used", error: null });
    expect((await press()).ok).toBe(true);
    expect(rpc).toHaveBeenCalledTimes(2);
    expect(doorArgs().otp_id).toBe(O);
  });

  it.each([
    ["cancelling", () => keyed(cancelWithCode, "test")(cancel)],
    ["a new mobile", () => keyed(changeMobile, "test")(change)],
  ])("and a wrong one does not, for %s", async (_what, press) => {
    rpc.mockResolvedValueOnce({ data: "wrong", error: null });
    expect(await press()).toEqual({ ok: false, errors: ["code_wrong"] });
    expect(rpc).toHaveBeenCalledTimes(1);
  });
});
