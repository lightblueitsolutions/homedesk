import { beforeEach, describe, expect, it, vi } from "vitest";

vi.mock("server-only", () => ({}));
vi.mock("next/headers", () => ({ headers: async () => new Headers() }));
vi.mock("@/core/auth/access", () => ({
  getAccess: async () => ({ kind: "staff", username: "demo.owner" }),
}));
vi.mock("@/core/auth/email", () => ({ isEmailConfigured: () => true }));
const emailCode = vi.fn<(to: string, code: string) => Promise<boolean>>(async () => true);
vi.mock("@/core/auth/sign-in", () => ({
  currentSessionId: async () => "s1",
  emailCode: (to: string, code: string) => emailCode(to, code),
}));
const rpc = vi.fn();
vi.mock("@/core/auth/supabase", () => ({ serverKeyClient: () => ({ rpc }) }));

import { seal, sealSecret } from "@/core/auth/seal";
import { hotp, newTotpSecret, stepAt } from "@/core/auth/totp";
import { giveFreshStep, startFreshStep, startMyAuthenticator } from "./two-factor-actions";

const totpCode = (secret: string, ms: number) => hotp(secret, stepAt(ms));
const answers = (...data: unknown[]) => {
  rpc.mockReset();
  for (const d of data) rpc.mockResolvedValueOnce({ data: d, error: null });
};
const sent = (n: number) => rpc.mock.calls[n]![1] as { p_action: string; p_args: object };

// Standard 8.1 §5.7 (DL-5872).
describe("a fresh second step", () => {
  beforeEach(() => {
    vi.stubEnv("TWO_FACTOR_KEY", "unit-test");
    emailCode.mockClear();
  });

  it("tells the browser to ask for the app code, and nothing of the secret", async () => {
    answers({ how: "app", secret_enc: "v1.x.y", last_step: 3 });
    expect(await startFreshStep()).toEqual({ ok: true, data: { how: "app", orEmail: false } });
    answers({ how: "app", secret_enc: "v1.x.y", last_step: 3, or_email: true });
    expect(await startFreshStep()).toEqual({ ok: true, data: { how: "app", orEmail: true } });
  });

  it("emails a code in place of the app when it is asked for", async () => {
    answers({ how: "email", outcome: "send", code: "123456", email: "a@test.invalid" });
    expect(await startFreshStep("email")).toEqual({
      ok: true,
      data: { how: "email", orEmail: false },
    });
    expect(sent(0).p_args).toMatchObject({ by: "email" });
    // Where the app alone counts, the database answers with the app: say so and send nothing.
    answers({ how: "app", secret_enc: "v1.x.y", last_step: 3, or_email: false });
    expect(await startFreshStep("email")).toEqual({ ok: false, errors: ["unavailable"] });
  });

  it("emails a code, and gives the browser neither the code nor the address", async () => {
    answers({ how: "email", outcome: "send", code: "123456", email: "a@test.invalid" });
    expect(await startFreshStep()).toEqual({ ok: true, data: { how: "email", orEmail: false } });
    expect(emailCode).toHaveBeenCalledWith("a@test.invalid", "123456");
  });

  it("says when the email did not go out, or too many were asked for", async () => {
    answers({ how: "email", outcome: "send", code: "123456", email: "a@test.invalid" });
    emailCode.mockResolvedValueOnce(false);
    expect(await startFreshStep()).toEqual({ ok: false, errors: ["code_not_sent"] });
    answers({ how: "email", outcome: "too_many_codes" });
    expect(await startFreshStep()).toEqual({ ok: false, errors: ["too_many_codes"] });
  });

  it("checks the app code here and hands on its 30 seconds, or nothing for a wrong one", async () => {
    const plain = newTotpSecret();
    const secret = { how: "app", secret_enc: seal(plain, sealSecret()!), last_step: 0 };
    answers(secret, { outcome: "ok" });
    expect(await giveFreshStep("app", totpCode(plain, Date.now()))).toEqual({
      ok: true,
      data: null,
    });
    expect(sent(1).p_action).toBe("fresh_step_give");
    expect(sent(1).p_args).toMatchObject({ step: expect.any(Number) });
    answers(secret, { outcome: "wrong" });
    const wrong = totpCode(newTotpSecret(), Date.now());
    expect(await giveFreshStep("app", wrong)).toEqual({ ok: false, errors: ["code_wrong"] });
    expect(sent(1).p_args).toMatchObject({ step: null });
  });

  it("hands an email code on for the database to check", async () => {
    answers({ outcome: "too_many" });
    expect(await giveFreshStep("email", " 123456 ")).toEqual({ ok: false, errors: ["too_many"] });
    expect(sent(0).p_args).toMatchObject({ code: "123456" });
  });

  it("refuses anything that is not a code", async () => {
    answers();
    expect((await giveFreshStep("app", 123456)).ok).toBe(false);
    expect((await giveFreshStep("sms", "123456")).ok).toBe(false);
    expect(rpc).not.toHaveBeenCalled();
  });
});

describe("a new authenticator app", () => {
  it("shows no key before the database allows it", async () => {
    rpc.mockReset();
    rpc.mockResolvedValueOnce({
      data: null,
      error: { message: "Confirm first.", hint: "fresh_step_needed", code: "P0001" },
    });
    expect(await startMyAuthenticator()).toEqual({ ok: false, errors: ["fresh_step_needed"] });
    expect(sent(0)).toMatchObject({ p_action: "my_authenticator", p_args: { check: true } });
  });

  it("then does", async () => {
    vi.stubEnv("TWO_FACTOR_KEY", "unit-test");
    answers({ saved: false });
    expect((await startMyAuthenticator()).ok).toBe(true);
  });
});
