import { describe, expect, it, vi } from "vitest";
import { render, screen } from "@testing-library/react";
import { MoneyTilesRow } from "./components/MoneyTiles";
import { CashOverviewScreen } from "./components/CashOverviewScreen";
import { buildMoneyCharts } from "./charts";
import { buildMoneyTiles, type PayLaterTile } from "./tiles";
import type { CashOverview } from "./model";

vi.mock("next/navigation", () => ({ useRouter: () => ({ push: vi.fn(), refresh: vi.fn() }) }));

const tiles = buildMoneyTiles(
  [
    {
      id: "a",
      business_date: "2026-12-01",
      kind: "advance",
      signed_amount: 500,
      job_id: "j1",
      payment_mode_id: "m",
      is_cash_like: false,
    },
    {
      id: "b",
      business_date: "2026-12-04",
      kind: "final",
      signed_amount: 1120,
      job_id: "j2",
      payment_mode_id: "m",
      is_cash_like: true,
    },
    {
      id: "c",
      business_date: "2026-11-02",
      kind: "final",
      signed_amount: 1450,
      job_id: "j3",
      payment_mode_id: "m",
      is_cash_like: true,
    },
  ],
  "2026-12-04",
);
const payLater: PayLaterTile = { owed: 8870, customers: 5, limitUsed: 40, isOn: true };
const labels = (c: HTMLElement) =>
  [...c.querySelectorAll(".money-tile__label")].map((e) => e.textContent);

describe("money overview tiles on screen", () => {
  it("shows the four tiles in the prototype's order with their notes, in the company's word", () => {
    const { container } = render(
      <MoneyTilesRow
        tiles={tiles}
        payLater={payLater}
        currency="INR"
        customerSingular="Patient"
        customerPlural="Patients"
      />,
    );
    expect(labels(container)).toEqual([
      "Recorded",
      "Pay on delivery",
      "Pay Later open",
      "Advance taken",
    ]);
    expect(screen.getByText("₹1,620.00")).toBeTruthy();
    expect(screen.getByText("+12% on November")).toBeTruthy();
    expect(screen.getByText("50% of orders")).toBeTruthy();
    expect(screen.getByText("5 patients · whole company")).toBeTruthy();
    expect(screen.getByText("for 1 order")).toBeTruthy();
    expect(screen.getByText("December so far")).toBeTruthy();
    const pl = screen.getByText("₹8,870.00");
    expect(pl.getAttribute("data-alert")).toBe("true");
    expect(pl.closest("a")!.getAttribute("href")).toBe("/money/pay-later");
  });

  it("names tips on their own line, and only when there are any (DL-5250)", () => {
    const row = (over: Partial<typeof tiles>) => (
      <MoneyTilesRow
        tiles={{ ...tiles, ...over }}
        payLater={null}
        currency="INR"
        customerSingular="Patient"
        customerPlural="Patients"
      />
    );
    const { rerender } = render(row({ tips: 45.5 }));
    const line = screen.getByText("Tips, not counted here: ₹45.50");
    expect(line.closest(".money-tile")!.textContent).toContain("₹1,620.00");
    rerender(row({ tips: 0 }));
    expect(screen.queryByText(/Tips/)).toBeNull();
  });

  it("says Pay Later covers the whole company when there are several branches; singular word for one", () => {
    render(
      <MoneyTilesRow
        tiles={tiles}
        payLater={{ ...payLater, customers: 1 }}
        currency="INR"
        customerSingular="Patient"
        customerPlural="Patients"
        allBranches
      />,
    );
    expect(screen.getByText("1 patient · whole company")).toBeTruthy();
    expect(screen.getByText("December so far · all branches")).toBeTruthy();
  });

  it("leaves out tiles the person may not read", () => {
    const { container, rerender } = render(
      <MoneyTilesRow
        tiles={null}
        payLater={payLater}
        currency="INR"
        customerSingular="C"
        customerPlural="Cs"
      />,
    );
    expect(labels(container)).toEqual(["Pay Later open"]);
    rerender(
      <MoneyTilesRow
        tiles={tiles}
        payLater={null}
        currency="INR"
        customerSingular="C"
        customerPlural="Cs"
      />,
    );
    expect(labels(container)).toEqual(["Recorded", "Pay on delivery", "Advance taken"]);
    rerender(
      <MoneyTilesRow
        tiles={null}
        payLater={null}
        currency="INR"
        customerSingular="C"
        customerPlural="Cs"
      />,
    );
    expect(container.querySelector(".money-tiles")).toBeNull();
  });

  it("on the cash overview: tiles first, then the pictures, then everything that was there", () => {
    const overview = {
      branches: [{ id: "b1", name: "Main" }],
      staff: [],
      drivers: [],
      waiting: [],
      handovers: [],
    } as unknown as CashOverview;
    const { container } = render(
      <CashOverviewScreen
        initial={overview}
        currency="INR"
        charts={{ ...buildMoneyCharts([], [], "2026-12-04"), tiles }}
        payLater={payLater}
        customerPlural="Patients"
        customerSingular="Patient"
        actions={{ load: vi.fn(), reverse: vi.fn(), charts: vi.fn() }}
      />,
    );
    const order = [".money-tiles", ".money-charts", ".money-totals"].map((s) =>
      container.querySelector(s),
    );
    expect(order.every(Boolean)).toBe(true);
    expect(
      order[0]!.compareDocumentPosition(order[1]!) & Node.DOCUMENT_POSITION_FOLLOWING,
    ).toBeTruthy();
    expect(
      order[1]!.compareDocumentPosition(order[2]!) & Node.DOCUMENT_POSITION_FOLLOWING,
    ).toBeTruthy();
    for (const text of [
      "Staff cash in hand",
      "Overdue",
      "External driver cash",
      "Recent handovers",
    ]) {
      expect(screen.getAllByText(text).length).toBeGreaterThan(0);
    }
  });
});

describe("money overview tiles: limits and edge cases", () => {
  it("a cut read says so on Recorded instead of a comparison", () => {
    render(
      <MoneyTilesRow
        tiles={{ ...tiles, partial: true }}
        payLater={null}
        currency="INR"
        customerSingular="C"
        customerPlural="Cs"
      />,
    );
    expect(screen.getAllByText("Very many payments: may be incomplete")).toHaveLength(3);
    expect(screen.queryByText(/on November/)).toBeNull();
  });

  it("a negative last month shows its amount, not 'nothing recorded'", () => {
    render(
      <MoneyTilesRow
        tiles={{ ...tiles, recordedPrev: -200 }}
        payLater={null}
        currency="INR"
        customerSingular="C"
        customerPlural="Cs"
      />,
    );
    expect(screen.getByText("November to this day: -₹200.00")).toBeTruthy();
  });
});
