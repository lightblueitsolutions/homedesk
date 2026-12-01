import { beforeEach, describe, expect, it, vi } from "vitest";

const rpc = vi.fn(async () => ({
  data: { ok: true, data: { entry_id: "e", balance: 5 } },
  error: null,
}));
let kind: "platform" | "support" | "staff" | null = "platform";

vi.mock("server-only", () => ({}));
vi.mock("next/headers", () => ({ headers: async () => new Headers() }));
// Phase 4: a platform user is a Super admin or a view-only Support user.
vi.mock("@/core/auth/access", () => ({
  getAccess: async () =>
    kind === "support"
      ? { kind: "platform", platformRole: "support" }
      : kind === "platform"
        ? { kind: "platform", platformRole: "super_admin" }
        : kind
          ? { kind }
          : null,
  isSuperAdmin: (a: { kind?: string; platformRole?: string } | null) =>
    a?.kind === "platform" && a.platformRole === "super_admin",
}));
vi.mock("@/core/auth/request", () => ({ visitorIp: () => "198.18.0.1" }));
vi.mock("@/core/auth/sign-in", () => ({ currentSessionId: async () => "session" }));
vi.mock("@/core/auth/supabase", () => ({ serverKeyClient: () => ({ rpc }) }));

const { addTemplate, correctCredits, switchTemplate, topUpCredits } =
  await import("./platform-actions");

const T = "a1b00000-0000-4000-8000-000000000001";
const K = "a1b00000-0000-4000-8000-000000000002";

beforeEach(() => {
  rpc.mockClear();
  kind = "platform";
});

describe("super admin SMS actions", () => {
  it("adds credits through one door call", async () => {
    expect(
      await topUpCredits({ tenantId: T, credits: "500", note: " Paid ", requestKey: K }),
    ).toEqual({ ok: true, data: { entry_id: "e", balance: 5 } });
    const [fn, args] = rpc.mock.calls[0] as unknown as [string, Record<string, unknown>];
    expect(fn).toBe("platform_sms_action");
    expect(args.p_action).toBe("top_up");
    expect(args.p_args).toEqual({ tenant_id: T, credits: 500, note: "Paid", request_key: K });
  });

  it("only a super admin may call", async () => {
    kind = "staff";
    expect(await topUpCredits({ tenantId: T, credits: 5, note: "x", requestKey: K })).toEqual({
      ok: false,
      errors: ["not_signed_in"],
    });
    kind = null;
    expect((await switchTemplate({ templateId: T, isActive: false })).ok).toBe(false);
    // Support is view only (Phase 4 section 3.1).
    kind = "support";
    expect(await topUpCredits({ tenantId: T, credits: 5, note: "x", requestKey: K })).toEqual({
      ok: false,
      errors: ["not_allowed"],
    });
    expect(rpc).not.toHaveBeenCalled();
  });

  it("refuses bad input before the database", async () => {
    expect(await topUpCredits({ tenantId: T, credits: "0", note: "x", requestKey: K })).toEqual({
      ok: false,
      errors: ["credits_invalid"],
    });
    expect(await topUpCredits({ tenantId: T, credits: 5, note: " ", requestKey: K })).toEqual({
      ok: false,
      errors: ["note_required"],
    });
    expect(
      (
        await correctCredits({
          tenantId: T,
          entryId: K,
          direction: "sideways" as "plus",
          credits: 1,
          note: "x",
          requestKey: K,
        })
      ).ok,
    ).toBe(false);
    expect(
      await addTemplate({ event: "otp_booking", language: "en", dltId: "1", body: "x" }),
    ).toEqual({ ok: false, errors: ["dlt_id_invalid", "body_invalid"] });
    expect(rpc).not.toHaveBeenCalled();
  });

  it("sends a correction with its direction", async () => {
    await correctCredits({
      tenantId: T,
      entryId: K,
      direction: "minus",
      credits: 3,
      note: "Wrong top-up",
      requestKey: K,
    });
    const [, args] = rpc.mock.calls[0] as unknown as [string, Record<string, unknown>];
    expect(args.p_action).toBe("correct");
    expect(args.p_args).toMatchObject({ entry_id: K, direction: "minus", credits: 3 });
  });

  it("maps the database's refusal to language keys", async () => {
    rpc.mockResolvedValueOnce({
      data: null,
      error: { hint: "sms_no_credits", code: "P0001" },
    } as never);
    expect(
      await correctCredits({
        tenantId: T,
        entryId: K,
        direction: "minus",
        credits: 3,
        note: "x",
        requestKey: K,
      }),
    ).toEqual({ ok: false, errors: ["sms_no_credits"] });
  });
});
