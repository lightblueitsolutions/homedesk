import { keyed } from "@/core/idempotency/keyed";
import { describe, expect, it, vi } from "vitest";

const rpc = vi.fn(async () => ({ data: { ok: true }, error: null }));
let emailReady = false;

vi.mock("server-only", () => ({}));
vi.mock("next/headers", () => ({ headers: async () => new Headers() }));
vi.mock("@/core/auth/access", () => ({
  getAccess: async () => ({ kind: "staff", tenantId: "tenant" }),
}));
vi.mock("@/core/auth/request", () => ({ visitorIp: () => "198.18.0.1" }));
vi.mock("@/core/auth/sign-in", () => ({ currentSessionId: async () => "session" }));
let storedIdle: number | null = 45;
const query = {
  select: () => query,
  eq: () => query,
  maybeSingle: async () => ({
    data:
      storedIdle === null
        ? null
        : {
            idle_sign_out_minutes: storedIdle,
            customer_label_singular: "Member",
            customer_label_plural: "Members",
            front_desk_label: "Reception",
          },
  }),
};
vi.mock("@/core/auth/supabase", () => ({
  serverKeyClient: () => ({ rpc }),
  userClient: async () => ({ from: () => query }),
}));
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

describe("company settings: automatic sign-out lives in Sign-in Rules (DL-3141)", () => {
  it("passes the stored value through and ignores one an old tab sends", async () => {
    storedIdle = 45;
    rpc.mockClear();
    expect((await keyed(saveCompanySettings)(settings("password"))).ok).toBe(true);
    expect(JSON.stringify(rpc.mock.calls[0])).toContain('"idle_sign_out_minutes":45');
  });

  it("never puts back words that Terminology changed meanwhile (DL-3321)", async () => {
    rpc.mockClear();
    expect((await keyed(saveCompanySettings)(settings("password"))).ok).toBe(true);
    const sent = JSON.stringify(rpc.mock.calls[0]);
    expect(sent).toContain('"customer_label_singular":"Member"');
    expect(sent).toContain('"customer_label_plural":"Members"');
    expect(sent).toContain('"front_desk_label":"Reception"');
    expect(sent).not.toContain("Patient");
  });

  it("saves nothing when the stored value cannot be read", async () => {
    storedIdle = null;
    rpc.mockClear();
    expect((await keyed(saveCompanySettings)(settings("password"))).ok).toBe(false);
    expect(rpc).not.toHaveBeenCalled();
    storedIdle = 45;
  });
});

describe("company settings: the retired sign-in method (DL-3120)", () => {
  it("no longer blocks a save while emails are not being sent: two-factor per role checks that now (DL-3125)", async () => {
    emailReady = false;
    for (const m of ["password_email_otp", "email_otp"]) {
      rpc.mockClear();
      expect((await keyed(saveCompanySettings)(settings(m))).ok).toBe(true);
      expect(rpc).toHaveBeenCalledOnce();
    }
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
