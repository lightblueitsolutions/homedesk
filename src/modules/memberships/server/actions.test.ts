import { keyed } from "@/core/idempotency/keyed";
import { beforeEach, describe, expect, it, vi } from "vitest";

type Rpc = (
  fn: string,
  args: Record<string, unknown>,
) => Promise<{ data: unknown; error: unknown }>;
const rpc = vi.fn<Rpc>(async () => ({ data: { ok: true, data: {} }, error: null }));
let signedIn = true;

vi.mock("server-only", () => ({}));
vi.mock("next/headers", () => ({
  headers: async () => new Headers({ host: "app.example", "x-forwarded-proto": "https" }),
}));
vi.mock("@/core/auth/access", () => ({
  getAccess: async () => (signedIn ? { kind: "staff", tenantId: "t1" } : null),
}));
vi.mock("@/core/auth/request", () => ({ visitorIp: () => "198.18.0.1" }));
vi.mock("@/core/auth/sign-in", () => ({ currentSessionId: async () => "session" }));
vi.mock("@/core/auth/supabase", () => ({ serverKeyClient: () => ({ rpc }) }));

const {
  cancelMembershipSale,
  extendMembership,
  membershipVisit,
  savePackage,
  sellMembership,
  shareWallet,
} = await import("./actions");

const id = (n: number) => `00000000-0000-4000-8000-${String(n).padStart(12, "0")}`;
const lastArgs = () => (rpc.mock.calls.at(-1) as unknown as [string, Record<string, unknown>])[1];
const pkg = (over: Record<string, unknown> = {}) => ({
  id: null,
  name: "Five washes",
  kind: "visit_bundle",
  visits: "5",
  workspaceIds: [id(1)],
  prepaidAmount: "",
  price: "999",
  validDays: "365",
  isActive: true,
  ...over,
});

beforeEach(() => {
  rpc.mockClear();
  signedIn = true;
});

describe("membership actions", () => {
  it("saves a visit package through the server-only door", async () => {
    rpc.mockResolvedValueOnce({ data: { ok: true, data: { id: id(9) } }, error: null });
    const r = await keyed(savePackage, "test")(pkg());
    expect(r).toEqual({ ok: true, data: { id: id(9) } });
    expect(rpc.mock.calls[0]?.[0]).toBe("keyed_action");
    expect((rpc.mock.calls[0]?.[1] as { p_door?: string }).p_door).toBe("memberships_action");
    expect(lastArgs()).toMatchObject({
      p_action: "save_package",
      p_args: {
        name: "Five washes",
        kind: "visit_bundle",
        visits: "5",
        price: "999",
        valid_days: "365",
      },
    });
  });
  it("refuses a package without what its kind needs, before the database", async () => {
    expect(await keyed(savePackage, "test")(pkg({ visits: "0" }))).toEqual({
      ok: false,
      errors: ["membership_visits_invalid"],
    });
    expect(await keyed(savePackage, "test")(pkg({ workspaceIds: [] }))).toEqual({
      ok: false,
      errors: ["membership_workspaces_required"],
    });
    expect(
      await keyed(savePackage, "test")(pkg({ kind: "prepaid_balance", prepaidAmount: "" })),
    ).toEqual({
      ok: false,
      errors: ["membership_prepaid_invalid"],
    });
    expect(rpc).not.toHaveBeenCalled();
  });
  it("sells only when the lines add up to the price", async () => {
    const base = {
      customerId: id(1),
      packageId: id(2),
      branchId: id(3),
      requestKey: id(4),
      price: 1000,
    };
    expect(await sellMembership({ ...base, lines: [{ modeId: id(5), amount: "900" }] })).toEqual({
      ok: false,
      errors: ["membership_lines_total"],
    });
    await sellMembership({
      ...base,
      lines: [
        { modeId: id(5), amount: "600" },
        { modeId: id(6), amount: "400", reference: "UPI 123" },
      ],
    });
    expect(lastArgs()).toMatchObject({
      p_action: "sell",
      p_args: {
        lines: [
          { payment_mode_id: id(5), amount: "600" },
          { payment_mode_id: id(6), amount: "400", reference: "UPI 123" },
        ],
      },
    });
  });
  it("uses and gives back a visit; giving back needs a reason", async () => {
    await membershipVisit({ jobId: id(1), requestKey: id(2) });
    expect(lastArgs()).toMatchObject({ p_action: "use_visit", p_args: { job_id: id(1) } });
    expect(await membershipVisit({ jobId: id(1), requestKey: id(2), give: true })).toEqual({
      ok: false,
      errors: ["reason_required"],
    });
    await membershipVisit({ jobId: id(1), requestKey: id(2), give: true, reason: "Wrong job" });
    expect(lastArgs()).toMatchObject({ p_action: "return_visit" });
  });
  it("cancels a sale only with a reason", async () => {
    expect(
      await cancelMembershipSale({ membershipId: id(1), reason: " ", requestKey: id(2) }),
    ).toEqual({ ok: false, errors: ["reason_required"] });
    expect(rpc).not.toHaveBeenCalled();
    await cancelMembershipSale({
      membershipId: id(1),
      reason: "Wrong person",
      requestKey: id(2),
    });
    expect(lastArgs()).toMatchObject({
      p_action: "cancel_sale",
      p_args: { membership_id: id(1), reason: "Wrong person" },
    });
  });
  it("extends with a date and a reason", async () => {
    expect(
      await extendMembership({
        membershipId: id(1),
        requestKey: id(2),
        newEndsOn: "soon",
        reason: "x",
      }),
    ).toEqual({ ok: false, errors: ["extend_date_invalid"] });
    await extendMembership({
      membershipId: id(1),
      requestKey: id(2),
      newEndsOn: "2027-12-31",
      reason: "Shop closed for a month",
    });
    expect(lastArgs()).toMatchObject({ p_action: "extend", p_args: { new_ends_on: "2027-12-31" } });
  });
  it("returns the wallet link and a WhatsApp link, never more", async () => {
    rpc.mockResolvedValueOnce({
      data: {
        ok: true,
        data: { token: "a".repeat(43), mobile: "9876543210", phone_code: "+91", company: "Demo" },
      },
      error: null,
    });
    const r = await shareWallet({ customerId: id(1), requestKey: id(2) });
    expect(r).toEqual({
      ok: true,
      data: {
        url: `https://app.example/w/${"a".repeat(43)}`,
        whatsApp: "https://wa.me/919876543210",
      },
    });
  });
  it("maps the database refusal and needs a signed-in person", async () => {
    rpc.mockResolvedValueOnce({ data: null, error: { hint: "visit_none_left", code: "23514" } });
    expect(await membershipVisit({ jobId: id(1), requestKey: id(2) })).toEqual({
      ok: false,
      errors: ["visit_none_left"],
    });
    signedIn = false;
    expect(await membershipVisit({ jobId: id(1), requestKey: id(2) })).toEqual({
      ok: false,
      errors: ["not_signed_in"],
    });
  });
});
