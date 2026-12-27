import { describe, expect, it, vi } from "vitest";
import { act, fireEvent, render, screen, within } from "@testing-library/react";
import type { ReactNode } from "react";
import { bindFormats, FALLBACK_REGIONAL } from "@/core/regional/bound";

const refresh = vi.fn();
vi.mock("next/navigation", () => ({
  useRouter: () => ({ refresh, push: vi.fn(), replace: vi.fn(), prefetch: vi.fn() }),
  usePathname: () => "/reports/month_statement",
  useSearchParams: () => new URLSearchParams(),
}));
vi.mock("next/link", () => ({
  default: ({ href, children, ...rest }: { href: string; children: ReactNode }) => (
    <a href={href} {...rest}>
      {children}
    </a>
  ),
}));
vi.mock("@/modules/reports/server/actions", () => ({
  askFile: vi.fn(),
  myFiles: vi.fn(),
  openFile: vi.fn(),
}));

import { RegionalProvider } from "@/core/regional/RegionalProvider";
import { buildDocument, type FileStart } from "@/modules/reports/server/document";
import { customerWords } from "@/modules/reports/model";
import { StatementScreen } from "./components/StatementScreen";
import {
  daysOf,
  monthFromQuery,
  monthsToChoose,
  statementSections,
  type MonthStatement,
  type SaveAnswer,
} from "./model";

const formats = bindFormats(FALLBACK_REGIONAL);
const P1 = "11111111-1111-4111-8111-111111111111";
const base: MonthStatement = {
  from: "2026-11-01",
  to: "2026-11-30",
  today: "2026-12-05",
  is_over: true,
  branch_id: P1,
  type_label: "Shop",
  branches: [
    { id: P1, name: "North", type_label: "Shop" },
    { id: "22222222-2222-4222-8222-222222222222", name: "South", type_label: "Shop" },
  ],
  can_export: true,
  can_compare: true,
  is_left_shown: true,
  open_days: [],
  billed: {
    written: 125000,
    corrections: -100,
    cancelled: 0,
    delivery_fees: 40,
    surcharges: 0,
    total: 124940,
    workspaces: [{ name: "Repairs", written: 125000, corrections: -100, total: 124900 }],
  },
  discounts: { points: 15, vouchers: 60 },
  received: {
    modes: [
      { name: "Cash", total: 900, is_money: true },
      { name: "Pay Later", total: 80, is_money: false },
    ],
    refunds: -20,
    corrections: 0,
    sold: 0,
    total: 980,
    money_in: 900,
  },
  tips: 5,
  cash: { received: 900, handed_over: 200, difference: -10 },
  pay_later: { charged: 80, paid_back: 30, written_off: 0, other: 0, change: 50 },
  owed: { orders: 700, pay_later: 50 },
  incentives: { earned: 90, settled: 0, promoters: 20 },
  driver_pay: { pay: 45, tips: 5, settled: 0 },
  left: { why: null, amount: 745 },
};
const show = (over: Partial<MonthStatement> = {}, isOwner = false, save = vi.fn()) =>
  render(
    <RegionalProvider settings={FALLBACK_REGIONAL}>
      <StatementScreen
        statement={{ ...base, ...over }}
        month="2026-11"
        words={customerWords("Customer", "Customers")}
        formats={formats}
        isOwner={isOwner}
        saveLeft={save}
      />
    </RegionalProvider>,
  );
const isOn = () => screen.getByRole("switch").getAttribute("aria-checked") === "true";
const amounts = (s: MonthStatement, key: string) =>
  Object.fromEntries(
    (statementSections(s).find((x) => x.key === key)?.lines ?? []).map((l) => [l.key, l.amount]),
  );

describe("month-end statement: its lines", () => {
  it("adds up in every section", () => {
    const left = amounts(base, "left");
    expect(left["left.money_in"]! + left["left.incentives"]! + left["left.driver_pay"]!).toBe(
      left["left.amount"],
    );
    const billed = amounts(base, "billed");
    expect(billed["billed.w0"]! + billed["billed.corrections"]!).toBe(billed["billed.bills"]);
    expect(billed["billed.bills"]! + billed["billed.delivery_fees"]!).toBe(billed["billed.total"]);
    const later = amounts(base, "pay_later");
    expect(later["pay_later.charged"]! + later["pay_later.paid_back"]!).toBe(
      later["pay_later.change"],
    );
    const received = amounts(base, "received");
    expect(received["received.m0"]! + received["received.m1"]!).toBe(received["received.total"]);
  });

  it("leaves out what the person may not see, and what the company hides", () => {
    const keys = (s: Partial<MonthStatement>) =>
      statementSections({ ...base, ...s }).map((x) => x.key);
    expect(keys({})).toEqual([
      "billed",
      "discounts",
      "received",
      "cash",
      "pay_later",
      "owed",
      "staff",
      "left",
    ]);
    expect(keys({ left: { why: "hidden", amount: null } })).not.toContain("left");
    expect(
      keys({
        incentives: null,
        driver_pay: null,
        left: { why: "staff_pay", amount: null },
        pay_later: null,
        owed: { orders: 700, pay_later: null },
      }),
    ).toEqual(["billed", "discounts", "received", "cash", "owed"]);
  });

  it("opens the report behind a line with the same days and place", () => {
    show();
    expect(screen.getByRole("link", { name: "Total received" }).getAttribute("href")).toBe(
      `/reports/collections?from=2026-11-01&to=2026-11-30&b=${P1}`,
    );
  });
});

describe("month-end statement: the page", () => {
  it("names the days nobody closed before any figure, and folds a long list", () => {
    const days = Array.from({ length: 9 }, (_, i) => `2026-11-0${i + 1}`);
    show({ open_days: [{ branch_id: P1, name: "North", days }] });
    const card = screen.getByText("Days not closed");
    expect(card.compareDocumentPosition(screen.getByText("Billed"))).toBe(
      Node.DOCUMENT_POSITION_FOLLOWING,
    );
    expect(screen.getByText("Show all 9")).toBeTruthy();
  });

  it("says that what is left is not profit", () => {
    show();
    expect(screen.getByText(/This is not profit/)).toBeTruthy();
    const row = screen.getByRole("rowheader", { name: "What is left" }).closest("tr")!;
    expect(within(row).getByText(formats.money(745))).toBeTruthy();
  });

  it("says so while the month is running", () => {
    show({ is_over: false, to: "2026-11-20" });
    expect(screen.getByText(/This month is not over/)).toBeTruthy();
  });

  it("gives only the Super Admin the switch, and puts it back when it is refused", async () => {
    show();
    expect(screen.queryByRole("switch")).toBeNull();
    const save = vi.fn(async (): Promise<SaveAnswer> => ({ ok: false, error: "failed" }));
    show({}, true, save);
    await act(async () => void fireEvent.click(screen.getByRole("switch")));
    expect(save).toHaveBeenCalledWith({ isShown: false }, expect.any(String));
    expect(screen.getByRole("alert").textContent).toBe("That did not save. Try again.");
    expect(isOn()).toBe(true);
    expect(refresh).not.toHaveBeenCalled();
    save.mockResolvedValueOnce({ ok: true });
    await act(async () => void fireEvent.click(screen.getByRole("switch")));
    expect(isOn()).toBe(false);
    expect(refresh).toHaveBeenCalledOnce();
  });
});

describe("month-end statement: which month", () => {
  it("starts at the last month that is over", () => {
    expect(monthFromQuery(undefined, "2026-01-05")).toBe("2025-12");
    expect(monthFromQuery("2026-01", "2026-01-05")).toBe("2026-01");
    expect(monthFromQuery("2026-02", "2026-01-05")).toBe("2025-12");
    expect(monthFromQuery("2026-13", "2026-01-05")).toBe("2025-12");
  });
  it("covers whole months, and the running one up to today", () => {
    expect(daysOf("2028-02", "2028-03-01")).toEqual({ from: "2028-02-01", to: "2028-02-29" });
    expect(daysOf("2026-12", "2026-12-05")).toEqual({ from: "2026-12-01", to: "2026-12-05" });
    expect(monthsToChoose("2026-02-05").slice(0, 3)).toEqual(["2026-02", "2026-01", "2025-12"]);
  });
});

describe("month-end statement: the file", () => {
  it("holds the days not closed and the same lines as the page", () => {
    const s = { ...base, open_days: [{ branch_id: P1, name: "North", days: ["2026-11-03"] }] };
    const doc = buildDocument(
      {
        key: "month_statement",
        date_kind: "range",
        company: "Demo Company",
        as_of: "2026-12-05T06:00:00Z",
        asked_by: "Demo Person",
        filters: { from: "2026-11-01", to: "2026-11-30" },
        settings: {},
        payload: s,
      } as unknown as FileStart,
      async () => null,
      formats,
    );
    expect(doc.title).toBe("Month-end statement");
    expect(doc.lines).toContain("Location: North");
    expect(doc.sections[0]!.foot).toContain("The cash was not counted");
    expect(doc.note).not.toContain("not over");
    expect(doc.sections.at(-1)!.foot).toContain("This is not profit");
    expect(doc.sections.map((x) => x.heading)).toEqual([
      "Days not closed",
      ...statementSections(s).map((x) => x.title),
    ]);
    const cells = doc.sections
      .slice(1)
      .flatMap((x) => [
        ...[...(x.rows as Iterable<unknown[][]>)].flat(),
        ...(x.totals ? [x.totals] : []),
      ]);
    expect(cells).toEqual(
      statementSections(s).flatMap((x) => x.lines.map((l) => [l.label, l.amount])),
    );
  });
});
