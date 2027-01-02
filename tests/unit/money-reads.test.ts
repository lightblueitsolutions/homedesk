import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { fakeDb, found, refused } from "./support/reads";

vi.mock("server-only", () => ({}));
const wallet = vi.hoisted(() => ({ rpc: vi.fn() }));
vi.mock("@/core/auth/supabase", () => ({ serverKeyClient: () => wallet }));
vi.mock("@/core/regional/server", () => ({
  getRegionalSettings: async (tenant: string, place: string) => ({ of: [tenant, place] }),
}));

import * as money from "@/modules/money/server/data";
import * as vouchers from "@/modules/vouchers/server/data";
import * as points from "@/modules/loyalty/server/data";
import * as memberships from "@/modules/memberships/server/data";
import * as offers from "@/modules/delivery-offers/server/data";
import * as matching from "@/modules/matching/server/data";
import { loadCalculatorPage } from "@/modules/incentive-calculator/server/page-data";

// The reads behind the money pages. Each runs as the signed-in person. What must hold: a refusal
// never becomes a figure, a list never holds more than the person's own, and a question that
// cannot be answered is not asked.

const T = "tenant-1";
const steps = (asked: unknown[][], i = 0) => asked[i]![1];

describe("a refused read shows nothing, never a made-up figure", () => {
  type Load = (db: never) => Promise<unknown>;
  const reads: Array<[name: string, door: string, load: Load, nothing: unknown]> = [
    ["the voucher list", "voucher_list", vouchers.loadVoucherList, null],
    ["an order's vouchers", "vouchers_for_job", (db) => vouchers.loadVouchersForJob(db, "j"), null],
    ["a customer's gifts", "customer_gifts", (db) => vouchers.loadCustomerGifts(db, "c"), []],
    ["the points settings", "loyalty_settings", (db) => points.loadLoyaltySettings(db, T), null],
    ["a customer's points", "points_customer", (db) => points.loadPointsCustomer(db, "c"), null],
    ["the points that end", "points_expiring", points.loadPointsEnding, null],
    ["an order's points", "points_for_job", (db) => points.loadPointsForJob(db, "j"), null],
    ["the packages", "membership_packages_list", memberships.loadPackages, null],
    [
      "a customer's packages",
      "customer_memberships_read",
      (db) => memberships.loadCustomerMemberships(db, "c"),
      null,
    ],
    [
      "an order's packages",
      "memberships_for_job",
      (db) => memberships.loadMembershipsForJob(db, "j"),
      null,
    ],
    ["the offers", "offers_settings", offers.loadOffersSettings, null],
    ["an order's offers", "offers_job_panel", (db) => offers.loadJobOffers(db, "j"), null],
    ["a customer's offers", "offers_customer", (db) => offers.loadCustomerOffers(db, "c"), null],
    ["the locations for cash", "money_my_branches", money.loadMoneyBranches, []],
    ["the payment modes", "payment_modes", (db) => money.loadPaymentModes(db, T), []],
  ];
  it.each(reads)("%s", async (_name, door, load, nothing) => {
    // Plain tables leave the answer to the row rules, so they never send rows beside an error.
    for (const answer of [refused, { data: [{ leaked: 1 }], error: { code: "42501" } }]) {
      const { db, asked } = fakeDb({ [door]: door === "payment_modes" ? refused : answer });
      expect(await load(db)).toEqual(nothing);
      expect(asked).toHaveLength(1);
    }
    // The database may also answer "nothing for you" without an error.
    expect(await load(fakeDb().db)).toEqual(nothing);
  });
  it.each(reads.filter((r) => r[1] !== "loyalty_settings"))("%s, when allowed", async (...r) => {
    const rows = [{ id: "1" }];
    expect(await r[2](fakeDb({ [r[1]]: found(rows) }).db)).toEqual(rows);
  });
});

describe("matching bills", () => {
  // Here a failed read stops the page: an empty comparison would read as "everything matches".
  it.each([
    ["the locations", "reconciliation_places", (db: never) => matching.loadPlaces(db, T)],
    ["the history", "reconciliation_history", (db: never) => matching.loadHistory(db, 1)],
    ["one result", "reconciliation_history", (db: never) => matching.loadUpload(db, "u")],
    [
      "its lines",
      "reconciliation_rows",
      (db: never) => matching.loadRows(db, "u", "missing" as never, 1),
    ],
    ["the download", "reconciliation_may_download", (db: never) => matching.mayDownload(db, "u")],
  ])("%s: a failed read is an error, not an empty list", async (_name, door, load) => {
    await expect(load(fakeDb({ [door]: refused }).db)).rejects.toEqual(refused.error);
  });

  it("the download is refused unless the database says yes in so many words", async () => {
    for (const [answer, may] of [
      [true, true],
      [false, false],
      [null, false],
      ["yes", false],
    ])
      expect(
        await matching.mayDownload(fakeDb({ reconciliation_may_download: found(answer) }).db, "u"),
      ).toBe(may);
  });

  it("asks for the page that is looked at, and only that page", async () => {
    const h = fakeDb({ reconciliation_history: found({ items: [] }) });
    await matching.loadHistory(h.db, 3);
    expect(h.asked).toEqual([["reconciliation_history", { p_limit: 20, p_offset: 40 }]]);
    expect(await matching.loadUpload(h.db, "u")).toBeNull();
    const r = fakeDb({ reconciliation_rows: found([]) });
    await matching.loadRows(r.db, "u", "missing" as never, 2);
    expect(steps(r.asked)).toEqual(
      expect.arrayContaining([
        ["eq", "upload_id", "u"],
        ["eq", "result", "missing"],
        ["range", 100, 199],
      ]),
    );
    // One fixed order, or a row could stand on two pages and another on none.
    expect((steps(r.asked) as unknown[][]).filter((step) => step[0] === "order")).toEqual([
      ["order", "file_row_number", { ascending: true, nullsFirst: false }],
      ["order", "invoice_number", { ascending: true }],
      ["order", "id", { ascending: true }],
    ]);
  });

  it("a location with its own date and number form brings it along", async () => {
    const places = [
      { id: "p1", own_format: true },
      { id: "p2", own_format: false },
    ];
    const { db } = fakeDb({ reconciliation_places: found(places) });
    expect(await matching.loadPlaces(db, T)).toEqual([
      { ...places[0], settings: { of: [T, "p1"] } },
      places[1],
    ]);
  });
});

describe("vouchers", () => {
  beforeEach(() => vi.spyOn(console, "error").mockImplementation(() => {}));
  afterEach(() => vi.restoreAllMocks());

  it("a voucher is offered for the person's own locations only", async () => {
    const { db, asked } = fakeDb({
      workspaces: found([{ id: "w", display_name: "Lab" }]),
      branches: found([
        { id: "b1", name: "Main" },
        { id: "b2", name: "North" },
      ]),
      roles: found([{ id: "r", name: "Driver", base_key: "driver" }]),
    });
    expect(await vouchers.loadVoucherFormLists(db, T, ["b2"])).toEqual({
      workspaces: [{ id: "w", name: "Lab" }],
      branches: [{ id: "b2", name: "North" }],
      roles: [{ id: "r", name: "Driver", base_key: "driver" }],
    });
    // Every list is asked for this company.
    for (let i = 0; i < 3; i++) expect(steps(asked, i)).toContainEqual(["eq", "tenant_id", T]);
  });

  it("a list that could not be read is empty, and the log keeps the reason without any data", async () => {
    const { db } = fakeDb({ workspaces: refused, branches: found([]), roles: found([]) });
    expect((await vouchers.loadVoucherFormLists(db, T, [])).workspaces).toEqual([]);
    expect(vi.mocked(console.error).mock.calls).toEqual([
      ["voucher lists: workspaces could not be read", "42501"],
    ]);
  });

  it("asks for no mobile numbers when no customer is named", async () => {
    const none = fakeDb();
    expect(await vouchers.loadNamedMobiles(none.db, [])).toEqual({});
    expect(none.asked).toEqual([]);
    const some = fakeDb({
      customers: found([
        { id: "c1", mobile: "+91" },
        { id: "c2", mobile: null },
      ]),
    });
    expect(await vouchers.loadNamedMobiles(some.db, ["c1", "c2"])).toEqual({ c1: "+91", c2: "" });
    expect(steps(some.asked)).toContainEqual(["in", "id", ["c1", "c2"]]);
  });

  it("no automatic VIP amount is not the same as an amount of zero", async () => {
    const amount = (v: unknown) => vouchers.loadVipAmount(fakeDb({ vip_settings: found(v) }).db, T);
    expect(await amount({ auto_vip_sales_amount: null })).toBeNull();
    expect(await amount(null)).toBeNull();
    expect(await amount({ auto_vip_sales_amount: "0" })).toBe(0);
    expect(await amount({ auto_vip_sales_amount: "50000.00" })).toBe(50000);
  });

  it("nobody is VIP by default", async () => {
    const vip = (v: unknown) => vouchers.loadCustomerVip(fakeDb({ customers: found(v) }).db, "c");
    expect(await vip(null)).toBeNull();
    expect(await vip({ is_vip: null, vip_since: null })).toEqual({
      is_vip: false,
      vip_since: null,
    });
    expect(await vip({ is_vip: true, vip_since: "2026-11-01" })).toEqual({
      is_vip: true,
      vip_since: "2026-11-01",
    });
  });
});

describe("points", () => {
  afterEach(() => vi.unstubAllEnvs());
  const job = { is_on: true, may_use: true, can_send_code: true, available: 5 };
  const load = (data: unknown) =>
    points.loadPointsForJob(fakeDb({ points_for_job: found(data) }).db, "j");

  it("no code is offered while the server cannot send one", async () => {
    vi.stubEnv("SMS_PROVIDER", "");
    expect(await load(job)).toEqual({ ...job, can_send_code: false });
    // Points that are off stay as they are.
    expect(await load({ is_on: false })).toEqual({ is_on: false });
  });
  it("the code is offered once the server can, and never against the database's word", async () => {
    vi.stubEnv("SMS_PROVIDER", "msg91");
    vi.stubEnv("MSG91_AUTH_KEY", "x");
    vi.stubEnv("SMS_SENDER_ID", "x");
    expect(await load(job)).toEqual(job);
    expect(await load({ ...job, can_send_code: false })).toEqual({ ...job, can_send_code: false });
  });
  it("settings: points that never end stay without an end, and numbers are numbers", async () => {
    const row = {
      is_loyalty_on: true,
      earn_percent: "2.50",
      no_earn_workspace_ids: null,
      is_earn_on_pay_later: false,
      expiry_months: null,
      is_voucher_with_points: true,
      min_redeem_points: "10",
    };
    const read = (over: object) =>
      points.loadLoyaltySettings(fakeDb({ loyalty_settings: found({ ...row, ...over }) }).db, T);
    expect(await read({})).toEqual({
      ...row,
      earn_percent: 2.5,
      min_redeem_points: 10,
      no_earn_workspace_ids: [],
    });
    expect((await read({ expiry_months: "12" }))?.expiry_months).toBe(12);
  });
});

describe("the shared wallet page", () => {
  const code = "a".repeat(43);
  beforeEach(() => wallet.rpc.mockReset());

  it.each(["", "short", "a".repeat(65), `${"a".repeat(42)}'`, `${"a".repeat(42)} `])(
    "a code that was never made is not looked up: %j",
    async (bad) => {
      expect(await memberships.loadWalletPage(bad)).toEqual({ state: "not_found" });
      expect(wallet.rpc).not.toHaveBeenCalled();
    },
  );
  it("says not found only when the database says so; no answer stops the page (DL-6231)", async () => {
    wallet.rpc.mockResolvedValue(found({ state: "not_found" }));
    expect(await memberships.loadWalletPage(code)).toEqual({ state: "not_found" });
    expect(wallet.rpc).toHaveBeenCalledWith("wallet_shared", { p_token: code });
    for (const answer of [refused, found(null)]) {
      wallet.rpc.mockResolvedValue(answer);
      await expect(memberships.loadWalletPage(code)).rejects.toThrow("could not be read");
    }
  });
  it("shows what the database gives for the code", async () => {
    wallet.rpc.mockResolvedValue(found({ state: "expired" }));
    expect(await memberships.loadWalletPage(code)).toEqual({ state: "expired" });
  });
});

describe("money settings and modes", () => {
  it("a company without settings yet is shown in rupees and Indian time", async () => {
    expect(await money.loadMoneySettings(fakeDb().db, T)).toEqual({
      currency: "INR",
      timeZone: "Asia/Kolkata",
      customerPlural: "Customers",
      customerSingular: "Customer",
    });
    const own = {
      currency_code: "AED",
      time_zone: "Asia/Dubai",
      customer_label_plural: "Patients",
      customer_label_singular: "Patient",
    };
    const { db, asked } = fakeDb({ tenant_settings: found(own) });
    expect(await money.loadMoneySettings(db, T)).toEqual({
      currency: "AED",
      timeZone: "Asia/Dubai",
      customerPlural: "Patients",
      customerSingular: "Patient",
    });
    expect(steps(asked)).toContainEqual(["eq", "tenant_id", T]);
  });
  it("offers this company's modes in use only: none switched off, none locked", async () => {
    const { db, asked } = fakeDb({ payment_modes: found([]) });
    await money.loadPaymentModes(db, T);
    expect(steps(asked)).toEqual(
      expect.arrayContaining([
        ["eq", "tenant_id", T],
        ["eq", "is_active", true],
        ["eq", "is_locked", false],
      ]),
    );
  });
  it("bill photos are not compared unless the company switched it on", async () => {
    const rules = (v: unknown) =>
      money.loadOrderMoneyRules(fakeDb({ tenant_settings: found(v) }).db, T);
    expect(await rules(null)).toEqual({ closeAlertAt: "07:00:00", isPhotoCheckOn: false });
    expect(await rules({ day_close_alert_at: "22:30:00", is_bill_photo_check_on: true })).toEqual({
      closeAlertAt: "22:30:00",
      isPhotoCheckOn: true,
    });
  });
  it("urgent orders: nothing is asked for an empty board, and only urgent ones are marked", async () => {
    const none = fakeDb();
    expect(await offers.loadUrgentIds(none.db, [])).toEqual(new Set());
    expect(none.asked).toEqual([]);
    const some = fakeDb({ jobs: found([{ id: "j2" }]) });
    expect(await offers.loadUrgentIds(some.db, ["j1", "j2"])).toEqual(new Set(["j2"]));
    expect(steps(some.asked)).toContainEqual(["eq", "is_urgent", true]);
    expect(await offers.loadUrgentIds(fakeDb({ jobs: refused }).db, ["j1"])).toEqual(new Set());
  });
});

describe("the incentive calculator page", () => {
  beforeEach(() => vi.useFakeTimers({ now: new Date("2028-02-28T20:00:00Z") }));
  afterEach(() => vi.useRealTimers());
  const options = { departments: [{ id: "w1", plans: [{ rule_id: "r1" }, { rule_id: "r2" }] }] };

  it("opens on the first plan the database gives this person, on the company's own day", async () => {
    const { db, asked } = fakeDb({
      incentive_calculator_options: found(options),
      incentive_calculator: found({ jobs: 3 }),
    });
    // 28 February 20:00 UTC is the 29th in India, in a leap year.
    expect(await loadCalculatorPage(db, T)).toEqual({
      options,
      initialMonth: { jobs: 3 },
      currency: "INR",
      dayOfMonth: 29,
      daysInMonth: 29,
    });
    expect(asked).toContainEqual([
      "incentive_calculator",
      { p_rule_id: "r1", p_workspace_id: "w1", p_avg_sale: null },
    ]);
  });
  it("asks for no plan when the person has none, or may not see it", async () => {
    for (const answer of [
      refused,
      found({ departments: [] }),
      found({ departments: [{ id: "w1", plans: [] }] }),
    ]) {
      const { db, asked } = fakeDb({ incentive_calculator_options: answer });
      expect((await loadCalculatorPage(db, T)).initialMonth).toBeNull();
      expect(asked.map((a) => a[0])).not.toContain("incentive_calculator");
    }
  });
  it("shows no month when the plan itself is refused", async () => {
    const { db } = fakeDb({
      incentive_calculator_options: found(options),
      incentive_calculator: refused,
    });
    expect((await loadCalculatorPage(db, T)).initialMonth).toBeNull();
  });
});
