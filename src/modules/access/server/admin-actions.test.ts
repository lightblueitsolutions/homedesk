import { keyed } from "@/core/idempotency/keyed";
import { describe, expect, it, vi } from "vitest";

const rpc = vi.fn(async () => ({ data: { ok: true }, error: null }));
let emailReady = false;

vi.mock("server-only", () => ({}));
vi.mock("next/headers", () => ({ headers: async () => new Headers() }));
vi.mock("@/core/auth/access", () => ({ getAccess: async () => ({ kind: "staff" }) }));
vi.mock("@/core/auth/request", () => ({ visitorIp: () => "198.18.0.1" }));
vi.mock("@/core/auth/sign-in", () => ({ currentSessionId: async () => "session" }));
vi.mock("@/core/auth/supabase", () => ({ serverKeyClient: () => ({ rpc }) }));
vi.mock("@/core/auth/email", () => ({ isEmailConfigured: () => emailReady }));

const { saveCompanySettings } = await import("./admin-actions");

const settings = (signInMethod: string) => ({
  displayName: "Demo Healthcare",
  customerLabelSingular: "Patient",
  customerLabelPlural: "Patients",
  frontDeskLabel: "Front desk",
  signInMethod,
  isOwnPasswordChangeAllowed: true,
  idleSignOutMinutes: 30,
  isFrontDeskHubTenantWide: false,
  isContactSharingOn: true,
  cashOverdueAfterHours: 12,
  externalDriverCashLimitAmount: "5000",
  cancellationControl: "any_staff_with_reason",
});

describe("company settings: sign-in by email code (review S2)", () => {
  it("refuses email-code methods while emails are not being sent", async () => {
    emailReady = false;
    rpc.mockClear();
    for (const m of ["password_email_otp", "email_otp"]) {
      expect(await keyed(saveCompanySettings)(settings(m))).toEqual({
        ok: false,
        errors: ["email_not_ready"],
      });
    }
    expect(rpc).not.toHaveBeenCalled();
  });

  it("still saves with Password while emails are not set up", async () => {
    emailReady = false;
    rpc.mockClear();
    expect((await keyed(saveCompanySettings)(settings("password"))).ok).toBe(true);
    expect(rpc).toHaveBeenCalledOnce();
  });

  it("allows email codes once the email service is set up", async () => {
    emailReady = true;
    rpc.mockClear();
    expect((await keyed(saveCompanySettings)(settings("email_otp"))).ok).toBe(true);
  });
});
