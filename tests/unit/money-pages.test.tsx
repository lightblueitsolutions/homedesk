import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { render } from "@testing-library/react";
import type { ReactElement } from "react";
import { fakeDb, found, refused } from "./support/reads";

// What each money page asks the database for the person who opens it, and what it hands to its
// screen. The page never decides who may see something: it asks as the signed-in person, shows what
// comes back, and a refusal or a failed read is never shown as a figure.

const state = vi.hoisted(() => ({
  me: {} as Record<string, unknown>,
  needs: [] as unknown[],
  db: null as unknown,
}));
vi.mock("server-only", () => ({}));
vi.mock("next/navigation", () => ({
  useRouter: () => ({ push: vi.fn(), refresh: vi.fn() }),
  usePathname: () => "/",
  notFound: () => {
    throw new Error("not found");
  },
}));
vi.mock("@/core/auth/access", async (original) => ({
  ...(await original<object>()),
  requireStaff: async (permission?: string) => {
    state.needs.push(permission);
    return state.me;
  },
}));
vi.mock("@/core/auth/supabase", () => ({ userClient: async () => state.db }));
vi.mock("@/core/regional/server", async () => {
  const { bindFormats, FALLBACK_REGIONAL } = await import("@/core/regional/bound");
  return {
    getFormats: async (_tenant: string, place?: string) =>
      Object.assign(bindFormats(FALLBACK_REGIONAL), { place: place ?? null }),
    getRegionalSettings: async () => null,
  };
});

import DayClosePage from "@/app/(staff)/money/close/page";
import ReceiveCashPage from "@/app/(staff)/money/receive/page";
import DeskStatementPage from "@/app/(staff)/money/statement/page";
import CashOverviewPage from "@/app/(staff)/money/cash/page";
import PayLaterPage from "@/app/(staff)/money/pay-later/page";
import PayLaterSettingsPage from "@/app/(staff)/money/pay-later/settings/page";
import MatchingPage from "@/app/(staff)/money/matching/page";
import MatchingResultPage from "@/app/(staff)/money/matching/[id]/page";
import MyEarningsPage from "@/app/(staff)/earnings/mine/page";
import LinesPage from "@/app/(staff)/earnings/lines/page";
import RulesPage from "@/app/(staff)/earnings/rules/page";
import PromoterPayPage from "@/app/(staff)/earnings/promoter-pay/page";
import ProfilesPage from "@/app/(staff)/earnings/payment-profiles/page";
import PayoutsPage from "@/app/(staff)/earnings/driver-payouts/page";
import FieldEarningsPage from "@/app/(field)/field/earnings/page";
import FieldDriverPayPage from "@/app/(field)/field/driver-pay/page";

type Answers = Parameters<typeof fakeDb>[0];
type Page = ReactElement<Record<string, unknown>>;
const id = (n: number) => `00000000-0000-4000-8000-${String(n).padStart(12, "0")}`;

/** Lays out the database's answers; gives back what was asked of it, by name. */
const database = (answers: Answers = {}) => {
  const { db, asked } = fakeDb(answers);
  state.db = db;
  return {
    of: (name: string) => asked.filter((a) => a[0] === name).map((a) => a[1]),
    names: () => asked.map((a) => a[0]),
  };
};
const props = (page: unknown) => (page as Page).props;
const person = (permissions: Record<string, string> = {}, isOwner = false) => {
  state.me = { kind: "staff", tenantId: "t1", isOwner, permissions };
};
const search = <T,>(q: T) => ({ searchParams: Promise.resolve(q) }) as never;

beforeEach(() => {
  vi.useFakeTimers({ toFake: ["Date"] });
  // Already 1 January in India, still the old year in UTC.
  vi.setSystemTime(new Date("2026-12-31T19:00:00Z"));
  state.needs = [];
  person();
});
afterEach(() => void vi.useRealTimers());

describe("a page whose reads all fail", () => {
  const pages: Array<[string, () => Promise<unknown>]> = [
    ["receive cash", () => ReceiveCashPage()],
    ["day-end close", () => DayClosePage(search({}))],
    ["desk statement", () => DeskStatementPage()],
    ["my earnings", () => MyEarningsPage()],
    ["incentive lines", () => LinesPage(search({}))],
    ["incentive rules", () => RulesPage()],
    ["promoter pay", () => PromoterPayPage()],
    ["payment profiles", () => ProfilesPage()],
    ["driver payouts", () => PayoutsPage()],
    ["my earnings on the phone", () => FieldEarningsPage()],
    ["my driver pay on the phone", () => FieldDriverPayPage()],
  ];
  const all: Answers = Object.fromEntries(
    [
      "money_my_branches",
      "money_desk_statement",
      "earnings_mine",
      "incentive_calculator_options",
      "promoter_pay_list",
      "earnings_lines",
      "earnings_rules",
      "earnings_options",
      "earnings_leavers",
      "driver_pay_profiles",
      "driver_pay_payouts",
      "driver_pay_mine",
    ].map((n) => [n, refused]),
  );
  it.each(pages)("%s opens without a single amount on it", async (_name, open) => {
    database(all);
    const { container } = render((await open()) as Page);
    expect(container.textContent).not.toBe("");
    expect(container.textContent).not.toMatch(/₹/);
  });

  it.each([
    ["cash overview", () => CashOverviewPage()],
    ["the pay-later list", () => PayLaterPage()],
    ["the pay-later settings", () => PayLaterSettingsPage()],
  ])("%s is no page at all", async (_name, open) => {
    database({
      money_cash_overview: refused,
      pay_later_list: refused,
      pay_later_settings: refused,
    });
    await expect(open()).rejects.toThrow("not found");
  });
});

describe("the location a cash page opens on", () => {
  const places = [
    { id: id(1), name: "Sees only", can_receive: false, can_close: false },
    { id: id(2), name: "Receives", can_receive: true, can_close: false },
    { id: id(3), name: "Closes", can_receive: true, can_close: true },
    { id: id(4), name: "Closes too", can_receive: false, can_close: true },
  ];
  const preview = (day: string) => ({ day, today: "2027-01-01" });
  const close = (day = "2026-12-30") =>
    database({
      money_my_branches: found(places),
      money_day_close_preview: (a) => found(preview((a as { p_day: string | null }).p_day ?? day)),
    });

  it("receive cash: the first one where the person may receive, and only its list is asked", async () => {
    const db = database({
      money_my_branches: found(places),
      money_receive_list: found({ staff: [] }),
    });
    expect(props(await ReceiveCashPage())).toMatchObject({
      initialBranchId: id(2),
      initialList: { staff: [] },
    });
    expect(db.of("money_receive_list")).toEqual([{ p_branch_id: id(2) }]);
  });

  it("receive cash: nothing is asked where the person may receive nowhere", async () => {
    const db = database({ money_my_branches: found([places[0]]) });
    expect(props(await ReceiveCashPage())).toMatchObject({
      initialBranchId: "",
      initialList: null,
    });
    expect(db.of("money_receive_list")).toEqual([]);
  });

  it("day-end close: the first location this person may close, on its first open day", async () => {
    const db = close();
    expect(props(await DayClosePage(search({})))).toMatchObject({
      initialBranchId: id(3),
      initial: { day: "2026-12-30" },
    });
    expect(db.of("money_day_close_preview")).toEqual([{ p_branch_id: id(3), p_day: null }]);
  });

  it("day-end close: never opens on a day to come", async () => {
    const db = close("2027-01-02");
    expect(props(await DayClosePage(search({})))).toMatchObject({ initial: { day: "2027-01-01" } });
    expect(db.of("money_day_close_preview")).toHaveLength(2);
  });

  it("day-end close: a link opens its own location and day", async () => {
    const db = close();
    await DayClosePage(search({ branch: id(4), day: "2026-12-28" }));
    expect(db.of("money_day_close_preview")).toEqual([{ p_branch_id: id(4), p_day: "2026-12-28" }]);
  });

  it.each([
    ["a location the person may not close", { branch: id(2), day: "2026-12-28" }],
    ["a location nobody knows", { branch: id(9), day: "2026-12-28" }],
    ["something that is no location", { branch: "1 or 1=1", day: "2026-12-28" }],
    ["a day without its location", { day: "2026-12-28" }],
  ])("day-end close: %s in a link opens the usual page", async (_name, q) => {
    const db = close();
    await DayClosePage(search(q));
    expect(db.of("money_day_close_preview")).toEqual([{ p_branch_id: id(3), p_day: null }]);
  });

  it("day-end close: a day that is no day is not passed on", async () => {
    const db = close();
    await DayClosePage(search({ branch: id(4), day: "yesterday" }));
    expect(db.of("money_day_close_preview")).toEqual([{ p_branch_id: id(4), p_day: null }]);
  });
});

describe("the day and month a page starts with", () => {
  it("is the company's own, not the server's", async () => {
    const db = database();
    expect(props(await DeskStatementPage()).day).toBe("2027-01-01");
    expect(db.of("money_desk_statement")).toEqual([{ p_day: "2027-01-01", p_staff_id: null }]);
    await MyEarningsPage();
    await FieldEarningsPage();
    expect(db.of("earnings_mine")).toEqual([{ p_month: "2027-01" }, { p_month: "2027-01" }]);
    const west = database({
      tenant_settings: found({ currency_code: "USD", time_zone: "America/New_York" }),
    });
    expect(props(await DeskStatementPage())).toMatchObject({ day: "2026-12-31", currency: "USD" });
    expect(west.of("money_desk_statement")).toHaveLength(1);
  });
});

describe("the cash overview", () => {
  const overview = { staff: [], drivers: [], waiting: [] };
  it("asks for the right to see all cash, and leaves Pay Later out when that read fails", async () => {
    database({
      money_cash_overview: found(overview),
      pay_later_list: { data: { total_owed: 500 }, error: { code: "57014" } },
    });
    expect(props(await CashOverviewPage())).toMatchObject({ initial: overview, payLater: null });
    expect(state.needs).toEqual(["money.view_all_cash"]);
  });

  it("hands on only the totals of Pay Later, never who owes them", async () => {
    const db = database({
      money_cash_overview: found(overview),
      pay_later_list: found({
        is_on: true,
        total_owed: 500,
        customers_owing: 1,
        rows: [{ customer_id: id(5), name: "Meera Nair", mobile: "+919822222202", balance: 500 }],
      }),
    });
    const given = props(await CashOverviewPage());
    expect(given.payLater).toBeTruthy();
    expect(db.of("pay_later_list")).toEqual([{ p_search: null, p_owing_only: true }]);
    expect(JSON.stringify(given)).not.toMatch(/Meera|9822222202/);
  });
});

describe("the pay-later list", () => {
  const list = { is_on: true, total_owed: 0, customers_owing: 0, rows: [] };
  it.each([
    ["in full", { "money.record_payment": "full" }, false, true],
    ["for the own orders only", { "money.record_payment": "own" }, false, false],
    ["not at all", {}, false, false],
    ["as the Owner", {}, true, true],
  ])("a person who may take payments %s: settling offered = last value", async (...row) => {
    const [, permissions, isOwner, offered] = row;
    person(permissions as Record<string, string>, isOwner);
    const db = database({ pay_later_list: found(list), pay_later_settings: refused });
    const given = props(await PayLaterPage());
    expect(db.of("pay_later_list")).toEqual([{ p_search: null, p_owing_only: true }]);
    expect(Boolean(given.payOff)).toBe(offered);
    // The settings are the Owner's: the link shows only when the database gives them.
    expect(given.showSettings).toBe(false);
  });

  it("the settings page shows what the database gives the Owner", async () => {
    database({ pay_later_settings: found({ is_on: true, default_limit: 1000 }) });
    expect(props(await PayLaterSettingsPage()).initial).toEqual({
      is_on: true,
      default_limit: 1000,
    });
  });
});

describe("incentives", () => {
  const mine = { month: "2027-01", totals: {}, lines: [], can_dispute: false };
  const options = (o: unknown) => ({
    incentive_calculator_options: found(o),
    earnings_mine: found(mine),
  });
  it.each([
    ["on, with a plan", { is_on: true, departments: [{}] }, true],
    ["on, without a plan for this person", { is_on: true, departments: [] }, false],
    ["off", { is_on: false, departments: [{}] }, false],
  ])("the calculator %s", async (_name, o, shown) => {
    database(options(o));
    const desk = render((await MyEarningsPage()) as Page);
    expect(desk.container.querySelectorAll('a[href="/earnings/calculator"]').length > 0).toBe(
      shown,
    );
    desk.unmount();
    const phone = render((await FieldEarningsPage()) as Page);
    expect(
      phone.container.querySelectorAll('a[href="/field/earnings/calculator"]').length > 0,
    ).toBe(shown);
  });

  it("my earnings asks for the person's own promoter pay only", async () => {
    const db = database();
    await MyEarningsPage();
    expect(db.of("promoter_pay_list")).toEqual([
      { p_month: "2027-01", p_status: null, p_mine: true },
    ]);
  });

  it.each([
    ["an approver", { "earnings.approve": "full" }, false, undefined, "pending_approval"],
    ["the Owner", {}, true, undefined, "pending_approval"],
    ["somebody who only settles", {}, false, undefined, "approved"],
    ["a notice about a dispute", {}, true, "disputed", "disputed"],
    ["a status nobody knows", {}, false, "everything", "approved"],
  ])("the lines open for %s on what waits", async (_name, permissions, isOwner, status, asked) => {
    person(permissions as Record<string, string>, isOwner);
    const db = database();
    const given = props(await LinesPage(search({ status })));
    expect(db.of("earnings_lines")).toMatchObject([{ p_status: asked, p_staff_id: null }]);
    // What the filter says and what is on screen are the same.
    expect(given.initialFilters).toMatchObject({ status: asked });
  });

  it("only the Owner's page asks who has left", async () => {
    const leaver = [{ staff_id: id(6), name: "Binu" }];
    let db = database({ earnings_leavers: found(leaver) });
    expect(props(await RulesPage()).leavers).toEqual([]);
    expect(db.of("earnings_leavers")).toHaveLength(0);
    person({}, true);
    db = database({ earnings_leavers: found(leaver) });
    expect(props(await RulesPage()).leavers).toEqual(leaver);
  });

  it("the promoter pay page asks for everybody's lines, the database decides which", async () => {
    const db = database();
    await PromoterPayPage();
    expect(db.of("promoter_pay_list")).toEqual([{ p_month: null, p_status: null, p_mine: false }]);
  });

  it("driver payouts open without a filter, and say so", async () => {
    const db = database();
    const none = { status: null, branchId: null, from: null, to: null };
    expect(props(await PayoutsPage()).initialFilters).toEqual(none);
    expect(db.of("driver_pay_payouts")).toEqual([
      { p_status: null, p_branch_id: null, p_from: null, p_to: null },
    ]);
  });
});

describe("matching bills", () => {
  const upload = {
    id: id(7),
    branch_id: id(2),
    branch_name: "North",
    file_name: "april.csv",
    compared_from: "2026-04-01",
    compared_to: "2026-04-30",
    matched_count: 1,
    amount_differs_count: 0,
    billing_only_count: 2,
    homedesk_only_count: 0,
    duplicate_count: 0,
    unreadable_count: 0,
  };
  const history = (items: unknown[]) => found({ items, total: items.length });
  const result = (which: string, q: { show?: string; page?: string } = {}) =>
    MatchingResultPage({
      params: Promise.resolve({ id: which }),
      searchParams: Promise.resolve(q),
    });

  it("both pages need the right to match, whatever the address says", async () => {
    database({ reconciliation_history: history([]), reconciliation_places: found([]) });
    await MatchingPage(search({}));
    await result(id(7));
    expect(state.needs).toEqual([
      "insights.reconciliation_upload",
      "insights.reconciliation_upload",
    ]);
  });

  it("a result that does not exist, or that is no result, reads no lines at all", async () => {
    for (const which of [id(7), "../secret"]) {
      const db = database({ reconciliation_history: history([]) });
      const { container, unmount } = render((await result(which)) as Page);
      expect(container.textContent).toMatch(/does not exist, or you may not see it/);
      expect(db.of("reconciliation_rows")).toEqual([]);
      // An address that is no number never reaches the database.
      expect(db.of("reconciliation_history")).toHaveLength(which === id(7) ? 1 : 0);
      unmount();
    }
  });

  it("opens on the kind that needs a look, in the location's own formats", async () => {
    const db = database({
      reconciliation_history: history([upload]),
      reconciliation_may_download: found(false),
      reconciliation_rows: found([]),
    });
    const given = props(await result(id(7), { show: "nonsense", page: "-3" }));
    expect(given).toMatchObject({ kind: "billing_only", page: 1, mayDownload: false });
    expect(given.formats).toMatchObject({ place: id(2) });
    expect(JSON.stringify(db.of("reconciliation_rows"))).toContain(
      '["eq","result","billing_only"]',
    );
  });

  it("offers no upload to a person without a location to match for", async () => {
    database({ reconciliation_history: history([]), reconciliation_places: found([]) });
    const { container } = render((await MatchingPage(search({}))) as Page);
    expect(container.textContent).toMatch(/You have no branch to match bills for/);
    expect(container.querySelector('input[type="file"]')).toBeNull();
  });
});
