import { beforeEach, describe, expect, it, vi } from "vitest";

// The server action with its outside world replaced: who is signed in, the session and the door.
const rpc = vi.fn();
vi.mock("next/headers", () => ({ headers: async () => new Headers() }));
vi.mock("@/core/auth/access", () => ({ getAccess: async () => ({ kind: "staff" }) }));
vi.mock("@/core/auth/request", () => ({ visitorIp: () => "198.51.100.9" }));
vi.mock("@/core/auth/sign-in", () => ({
  currentSessionId: async () => "22222222-2222-4222-8222-222222222222",
}));
vi.mock("@/core/auth/supabase", () => ({
  userClient: async () => ({}),
  serverKeyClient: () => ({ rpc }),
}));

const { completeAndCollect } = await import("./actions");

const job = "11111111-1111-4111-8111-111111111111";
const mode = "33333333-3333-4333-8333-333333333333";
const save = (expectedBalance: unknown) =>
  completeAndCollect({
    jobId: job,
    invoiceNumber: "INV-1",
    invoiceAmount: "1000",
    payments: [{ modeId: mode, amount: "400", reference: null, payLaterOverrideReason: null }],
    proofNote: null,
    collectedByStaffId: null,
    collectedByDriverId: null,
    expectedBalance,
    requestKey: "44444444-4444-4444-8444-444444444444",
  });

describe("completeAndCollect (server action)", () => {
  beforeEach(() => {
    rpc.mockReset();
    rpc.mockResolvedValue({ data: { data: { completed: true } }, error: null });
  });

  it("sends an advance paid before the invoice: 600 advance, invoice 1,000, 400 cash (re-review B3)", async () => {
    // The window opened with no invoice and 600 paid, so it showed a balance of -600.
    expect(await save("-600.00")).toEqual({ ok: true, data: { completed: true } });
    expect(rpc).toHaveBeenCalledTimes(1);
    const args = rpc.mock.calls[0]![1].p_args;
    expect(args.expected_balance).toBe("-600.00");
    expect(args.invoice_amount).toBe("1000");
    expect(args.payments).toEqual([
      { payment_mode_id: mode, amount: "400", reference: null, pay_later_override_reason: null },
    ]);
  });

  it("accepts the balance as a number too, below zero included", async () => {
    expect((await save(-600)).ok).toBe(true);
    expect(rpc.mock.calls[0]![1].p_args.expected_balance).toBe("-600");
  });

  it("refuses a missing or malformed balance before reaching the database", async () => {
    for (const bad of [undefined, "", "abc", "--5", "1.234", "- 5"]) {
      expect((await save(bad)).ok).toBe(false);
    }
    expect(rpc).not.toHaveBeenCalled();
  });
});
