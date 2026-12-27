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

const { saveBranch, saveCompanySettings } = await import("./admin-actions");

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

describe("company settings: the financial year (DL-5865)", () => {
  it("sends a chosen month, nothing when none was chosen, and refuses anything else", async () => {
    const send = async (financialYearStartMonth: unknown) => {
      rpc.mockClear();
      return keyed(
        saveCompanySettings,
        "test",
      )({ ...settings("password"), financialYearStartMonth });
    };
    expect((await send(7)).ok).toBe(true);
    expect(JSON.stringify(rpc.mock.calls[0])).toContain('"financial_year_start_month":7');
    expect((await send(null)).ok).toBe(true);
    expect(JSON.stringify(rpc.mock.calls[0])).not.toContain("financial_year_start_month");
    for (const wrong of [0, 13, 1.5, "4"]) expect((await send(wrong)).ok).toBe(false);
    expect(rpc).not.toHaveBeenCalled();
  });
});

describe("company settings: automatic sign-out lives in Sign-in Rules (DL-3141)", () => {
  it("passes the stored value through and ignores one an old tab sends", async () => {
    storedIdle = 45;
    rpc.mockClear();
    expect((await keyed(saveCompanySettings, "test")(settings("password"))).ok).toBe(true);
    expect(JSON.stringify(rpc.mock.calls[0])).toContain('"idle_sign_out_minutes":45');
  });

  it("never puts back words that Terminology changed meanwhile (DL-3321)", async () => {
    rpc.mockClear();
    expect((await keyed(saveCompanySettings, "test")(settings("password"))).ok).toBe(true);
    const sent = JSON.stringify(rpc.mock.calls[0]);
    expect(sent).toContain('"customer_label_singular":"Member"');
    expect(sent).toContain('"customer_label_plural":"Members"');
    expect(sent).toContain('"front_desk_label":"Reception"');
    expect(sent).not.toContain("Patient");
  });

  it("saves nothing when the stored value cannot be read", async () => {
    storedIdle = null;
    rpc.mockClear();
    expect((await keyed(saveCompanySettings, "test")(settings("password"))).ok).toBe(false);
    expect(rpc).not.toHaveBeenCalled();
    storedIdle = 45;
  });
});

describe("company settings: the retired sign-in method (DL-3120)", () => {
  it("no longer blocks a save while emails are not being sent: two-factor per role checks that now (DL-3125)", async () => {
    emailReady = false;
    for (const m of ["password_email_otp", "email_otp"]) {
      rpc.mockClear();
      expect((await keyed(saveCompanySettings, "test")(settings(m))).ok).toBe(true);
      expect(rpc).toHaveBeenCalledOnce();
    }
  });

  it("still saves with Password while emails are not set up", async () => {
    emailReady = false;
    rpc.mockClear();
    expect((await keyed(saveCompanySettings, "test")(settings("password"))).ok).toBe(true);
    expect(rpc).toHaveBeenCalledOnce();
  });

  it("allows email codes once the email service is set up", async () => {
    emailReady = true;
    rpc.mockClear();
    expect((await keyed(saveCompanySettings, "test")(settings("email_otp"))).ok).toBe(true);
  });
});

describe("the short name of a location (DL-5864)", () => {
  const save = async (extra: Record<string, unknown>) => {
    rpc.mockClear();
    const r = await saveBranch(
      { branchId: null, contactEmail: "a@example.com", address: {}, ...extra },
      "00000000-0000-4000-8000-0000000000ab",
    );
    return { r, sent: JSON.stringify(rpc.mock.calls) };
  };
  it("is sent as typed, and left out when the form does not know it", async () => {
    expect((await save({ shortName: "North" })).sent).toContain('"short_name":"North"');
    expect((await save({})).sent).not.toContain("short_name");
  });
  it("is refused before the database when it is far too long", async () => {
    expect((await save({ shortName: "x".repeat(16) })).r.ok).toBe(false);
    expect(rpc).not.toHaveBeenCalled();
  });
});

describe("the map link of a location (DL-5925)", () => {
  const branch = (mapLink: string) => ({
    branchId: "00000000-0000-4000-8000-000000000001",
    name: "East Office",
    tradeName: "Demo",
    typeLabel: "Office",
    parentBranchId: null,
    address: { line1: "1 Road", line2: "", line3: "", city: "Kochi", state: "IN-KL" },
    mapLink,
    phone: "+914840000002",
    googleReviewLink: "",
    contactEmail: "east@example.com",
    workspaceIds: [],
    managerIds: [],
    comparisonManagerIds: [],
    inChargeStaffId: null,
    inChargeCan: [],
  });
  const saved = async (link: string, answer: typeof fetch) => {
    rpc.mockClear();
    vi.stubGlobal("fetch", answer);
    await saveBranch(branch(link), "00000000-0000-4000-8000-0000000000aa");
    vi.unstubAllGlobals();
    return JSON.stringify(rpc.mock.calls);
  };
  const to = (location: string) =>
    vi.fn(async () => new Response(null, { status: 302, headers: { location } })) as typeof fetch;

  it("opens a short link and keeps the full one", async () => {
    const full = "https://www.google.com/maps/place/x/@10.1,76.2,17z";
    expect(await saved("https://maps.app.goo.gl/abc", to(full))).toContain(full);
  });
  it("keeps only the place of a very long one", async () => {
    const full = `https://www.google.com/maps/place/${"x".repeat(600)}/@10.1,76.2,17z`;
    expect(await saved("https://maps.app.goo.gl/abc", to(full))).toContain(
      "https://www.google.com/maps?q=10.1,76.2",
    );
  });
  it("keeps the short link when it cannot be opened, or leads elsewhere", async () => {
    const down = vi.fn(async () => {
      throw new Error("down");
    }) as unknown as typeof fetch;
    expect(await saved("https://maps.app.goo.gl/abc", down)).toContain("goo.gl/abc");
    const elsewhere = await saved("https://maps.app.goo.gl/abc", to("https://evil.example/?q=1,2"));
    expect(elsewhere).toContain("goo.gl/abc");
    expect(elsewhere).not.toContain("evil");
  });
  it("never opens any other address", async () => {
    const f = to("https://www.google.com/maps?q=1,2");
    await saved("https://evil.example/x", f);
    expect(f).not.toHaveBeenCalled();
  });
});
