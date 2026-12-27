import { keyed } from "@/core/idempotency/keyed";
import { beforeEach, describe, expect, it, vi } from "vitest";

type Rpc = (
  fn: string,
  args: Record<string, unknown>,
) => Promise<{ data: unknown; error: unknown }>;
const rpc = vi.fn<Rpc>(async () => ({ data: { ok: true, data: {} }, error: null }));
const userRpc = vi.fn<Rpc>(async () => ({ data: [], error: null }));
let signedIn = true;
let customers: { id: string; mobile: string }[] = [];

vi.mock("server-only", () => ({}));
vi.mock("next/headers", () => ({ headers: async () => new Headers() }));
vi.mock("@/core/auth/access", () => ({
  getAccess: async () => (signedIn ? { kind: "staff", tenantId: "t1" } : null),
}));
vi.mock("@/core/auth/request", () => ({ visitorIp: () => "198.18.0.1" }));
vi.mock("@/core/auth/sign-in", () => ({ currentSessionId: async () => "session" }));
const chain = (rows: unknown) => {
  const q: Record<string, unknown> = {};
  for (const m of ["select", "in", "eq"]) q[m] = () => q;
  q.maybeSingle = async () => ({ data: { time_zone: "Asia/Kolkata" }, error: null });
  q.then = (r: (v: unknown) => unknown) => r({ data: rows, error: null });
  return q;
};
vi.mock("@/core/auth/supabase", () => ({
  serverKeyClient: () => ({ rpc }),
  userClient: async () => ({
    from: (table: string) => chain(table === "customers" ? customers : []),
    rpc: userRpc,
  }),
}));

const { applyVoucher, couponCodesCsv, makeCoupons, removeVoucher, saveVoucher, setVip } =
  await import("./actions");

const J = "a1b00000-0000-4000-8000-000000000001";
const K = "a1b00000-0000-4000-8000-000000000002";
const V = "a1b00000-0000-4000-8000-000000000003";
const lastArgs = () => (rpc.mock.calls.at(-1) as unknown as [string, Record<string, unknown>])[1];
const form = (over: Record<string, unknown> = {}) => ({
  id: null,
  name: "Flat 300",
  kind: "flat_off",
  value: "300",
  maxDiscount: "",
  minInvoice: "",
  workspaceIds: [J],
  branchIds: [K],
  audience: "everyone",
  namedMobiles: "",
  howApplied: "staff_picks",
  code: "",
  validFrom: "2026-12-01T09:00",
  validTo: "2026-12-31T21:00",
  isFlash: false,
  weekdays: [],
  timeFrom: "",
  timeTo: "",
  budget: "1000",
  usesLimit: "",
  perCustomerLimit: "1",
  applyRoleIds: [],
  isActive: true,
  ...over,
});

beforeEach(() => {
  rpc.mockClear();
  userRpc.mockClear();
  signedIn = true;
  customers = [];
});

describe("voucher server actions", () => {
  it("saves a voucher with dates read in the company's time zone", async () => {
    await keyed(saveVoucher, "test")(form());
    expect(lastArgs().p_action).toBe("save");
    expect(lastArgs().p_args).toMatchObject({
      name: "Flat 300",
      kind: "flat_off",
      value: "300",
      valid_from: "2026-12-01T03:30:00.000Z",
      valid_to: "2026-12-31T15:30:00.000Z",
      budget: "1000",
      uses_limit: "",
      per_customer_limit: "1",
      weekdays: [],
      is_coupon: false,
    });
  });

  it("sends a coupon as a code voucher without a shared code, and a flash sale's days and hours", async () => {
    await keyed(
      saveVoucher,
      "test",
    )(
      form({
        howApplied: "coupon",
        isFlash: true,
        weekdays: [6, 6],
        timeFrom: "17:00",
        timeTo: "19:00",
      }),
    );
    expect(lastArgs().p_args).toMatchObject({
      how_applied: "code",
      is_coupon: true,
      code: "",
      weekdays: [6],
      time_from: "17:00",
      time_to: "19:00",
    });
  });

  it("refuses bad forms before the database", async () => {
    expect(await keyed(saveVoucher, "test")(form({ name: " ", value: "0" }))).toEqual({
      ok: false,
      errors: ["name_required", "voucher_value_invalid"],
    });
    expect(await keyed(saveVoucher, "test")(form({ kind: "percent_off", value: "120" }))).toEqual({
      ok: false,
      errors: ["voucher_value_invalid"],
    });
    expect(await keyed(saveVoucher, "test")(form({ validTo: "2026-11-01T09:00" }))).toEqual({
      ok: false,
      errors: ["voucher_dates_invalid"],
    });
    expect(
      await keyed(
        saveVoucher,
        "test",
      )(form({ isFlash: true, weekdays: [6], timeFrom: "19:00", timeTo: "17:00" })),
    ).toEqual({ ok: false, errors: ["voucher_hours_invalid"] });
    expect(await keyed(saveVoucher, "test")(form({ howApplied: "code", code: "a b" }))).toEqual({
      ok: false,
      errors: ["voucher_code_invalid"],
    });
    expect(await keyed(saveVoucher, "test")(form({ usesLimit: "0" }))).toEqual({
      ok: false,
      errors: ["limit_invalid"],
    });
    expect((await keyed(saveVoucher, "test")(form({ workspaceIds: ["x"] }))).ok).toBe(false);
    expect(rpc).not.toHaveBeenCalled();
  });

  it("finds named customers by their mobile numbers, and refuses an unknown one", async () => {
    customers = [{ id: V, mobile: "9811100001" }];
    await keyed(saveVoucher, "test")(form({ audience: "named", namedMobiles: "98111 00001" }));
    expect(lastArgs().p_args).toMatchObject({ audience: "named", named_customer_ids: [V] });
    rpc.mockClear();
    expect(
      await keyed(
        saveVoucher,
        "test",
      )(form({ audience: "named", namedMobiles: "9811100001\n9811100009" })),
    ).toEqual({ ok: false, errors: ["voucher_named_unknown"] });
    expect(rpc).not.toHaveBeenCalled();
  });

  it("applies a picked voucher or a typed code, never both", async () => {
    rpc.mockResolvedValueOnce({ data: { ok: true, data: { discount: 300 } }, error: null });
    expect(
      await applyVoucher({ jobId: J, voucherId: V, billAmount: "1000", requestKey: K }),
    ).toEqual({ ok: true, data: { discount: 300 } });
    expect(lastArgs().p_args).toEqual({
      job_id: J,
      voucher_id: V,
      bill_amount: "1000",
      request_key: K,
    });
    await applyVoucher({
      jobId: J,
      voucherId: V,
      code: " save10 ",
      billAmount: "1000",
      requestKey: K,
    });
    expect(lastArgs().p_args).toEqual({
      job_id: J,
      code: "SAVE10",
      bill_amount: "1000",
      request_key: K,
    });
    rpc.mockClear();
    expect(await applyVoucher({ jobId: J, billAmount: "1000", requestKey: K })).toEqual({
      ok: false,
      errors: ["voucher_pick_required"],
    });
    expect(await applyVoucher({ jobId: J, voucherId: V, billAmount: "0", requestKey: K })).toEqual({
      ok: false,
      errors: ["amount_invalid"],
    });
    expect(rpc).not.toHaveBeenCalled();
  });

  it("maps the database's refusals", async () => {
    rpc.mockResolvedValueOnce({
      data: null,
      error: { hint: "voucher_budget_used_up", code: "23514" },
    });
    expect(
      await applyVoucher({ jobId: J, voucherId: V, billAmount: "1000", requestKey: K }),
    ).toEqual({ ok: false, errors: ["voucher_budget_used_up"] });
  });

  it("needs a reason to remove, a sign-in for everything, and 1 to 1,000 coupons", async () => {
    expect(await removeVoucher({ jobId: J, reason: " ", requestKey: K })).toEqual({
      ok: false,
      errors: ["reason_required"],
    });
    expect(await keyed(makeCoupons, "test")({ voucherId: V, count: "1001" })).toEqual({
      ok: false,
      errors: ["coupon_count_invalid"],
    });
    signedIn = false;
    expect(await keyed(setVip, "test")({ customerId: J, isVip: true })).toEqual({
      ok: false,
      errors: ["not_signed_in"],
    });
    expect(rpc).not.toHaveBeenCalled();
  });

  it("downloads coupon codes as the signed-in person, and nothing when the database says no", async () => {
    userRpc.mockResolvedValueOnce({ data: [{ code: "ABCD2345", used_at: null }], error: null });
    expect(await couponCodesCsv({ voucherId: V })).toEqual({
      ok: true,
      data: { csv: "code,used\r\nABCD2345,no\r\n" },
    });
    expect(userRpc).toHaveBeenCalledWith("voucher_coupon_codes", { p_voucher_id: V });
    userRpc.mockResolvedValueOnce({ data: null, error: null });
    expect(await couponCodesCsv({ voucherId: V })).toEqual({ ok: false, errors: ["not_allowed"] });
    expect(rpc).not.toHaveBeenCalled();
  });
});
