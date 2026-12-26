import { describe, expect, it, vi } from "vitest";
import { act, fireEvent, render, screen, within } from "@testing-library/react";
import { CashOverviewScreen } from "./components/CashOverviewScreen";
import { MoneyChartsPanel } from "./components/MoneyCharts";
import { buildMoneyCharts, type ChartMode } from "./charts";
import type { CashOverview } from "./model";

vi.mock("next/navigation", () => ({ useRouter: () => ({ push: vi.fn(), refresh: vi.fn() }) }));

const modes: ChartMode[] = [
  { id: "cash", name: "Cash", sort_order: 1 },
  { id: "upi", name: "UPI", sort_order: 2 },
];
const charts = buildMoneyCharts(
  [
    {
      business_date: "2026-12-04",
      payment_mode_id: "cash",
      is_cash_like: true,
      money_in: 1250,
      tip_amount: 0,
    },
    {
      business_date: "2026-12-04",
      payment_mode_id: "upi",
      is_cash_like: false,
      money_in: 3750,
      tip_amount: 0,
    },
    {
      business_date: "2026-12-02",
      payment_mode_id: "upi",
      is_cash_like: false,
      money_in: -100,
      tip_amount: 0,
    },
  ],
  modes,
  "2026-12-04",
);

const overview: CashOverview = {
  branches: [
    { id: "b1", name: "Main" },
    { id: "b2", name: "North" },
  ],
  staff: [],
  drivers: [],
  waiting: [],
  handovers: [],
} as unknown as CashOverview;

describe("money overview pictures", () => {
  it("shows both pictures with their written form, in the company's word for customers", () => {
    render(<MoneyChartsPanel charts={charts} currency="INR" customerPlural="Patients" />);
    expect(screen.getByRole("heading", { name: "Each day" })).toBeTruthy();
    expect(screen.getByRole("heading", { name: "How patients paid" })).toBeTruthy();
    const ring = screen.getByRole("heading", { name: "How patients paid" }).closest("section")!;
    const items = within(ring).getAllByRole("listitem");
    expect(items.map((li) => li.textContent)).toEqual(["Cash₹1,250.0026%", "UPI₹3,650.0074%"]);
    // 14 columns, one per day.
    expect(document.querySelectorAll(".money-bars__col")).toHaveLength(14);
    // The written form lists every day, a refund-only day with its minus.
    fireEvent.click(screen.getByText("Figures by day"));
    expect(screen.getByText(/Cash ₹0.00 · Non-cash -₹100.00 · Total -₹100.00/)).toBeTruthy();
    // The middle of the ring is the net total, the same as the bars (review S3).
    expect(ring.querySelector(".money-ring__middle b")!.textContent).toBe("₹4.9K");
  });

  it("tips are shown on their own, and only when there are any", () => {
    const withTips = buildMoneyCharts(
      [
        {
          business_date: "2026-12-04",
          payment_mode_id: "cash",
          is_cash_like: true,
          money_in: 500,
          tip_amount: 30,
        },
      ],
      modes,
      "2026-12-04",
    );
    const { rerender } = render(
      <MoneyChartsPanel charts={withTips} currency="INR" customerPlural="Customers" />,
    );
    expect(screen.getByText("Tips, not part of these figures: ₹30.00")).toBeTruthy();
    fireEvent.click(screen.getByText("Figures by day"));
    expect(
      screen.getByText("Cash ₹500.00 · Non-cash ₹0.00 · Total ₹500.00 · Tips ₹30.00"),
    ).toBeTruthy();
    rerender(<MoneyChartsPanel charts={charts} currency="INR" customerPlural="Customers" />);
    expect(screen.queryByText(/^Tips/)).toBeNull();
  });

  it("the plot itself is hidden from screen readers (the figures carry it)", () => {
    const { container } = render(
      <MoneyChartsPanel charts={charts} currency="INR" customerPlural="Customers" />,
    );
    expect(container.querySelector(".money-bars")!.getAttribute("aria-hidden")).toBe("true");
  });

  it("shows the day's figures on hover", () => {
    render(<MoneyChartsPanel charts={charts} currency="INR" customerPlural="Customers" />);
    const cols = document.querySelectorAll(".money-bars__col");
    fireEvent.mouseEnter(cols[13]!);
    const tip = document.querySelector(".money-bars__tip")!;
    expect(tip.textContent).toContain("₹5,000.00");
    expect(tip.textContent).toContain("Fri, 4 Dec");
    // Anchored at its own width's share, so the last day's box ends at the plot's right edge.
    expect((tip as HTMLElement).style.transform).toMatch(/^translateX\(-96\.4/);
  });

  it("draws no ring when refunds outweigh takings in the window", () => {
    const net = buildMoneyCharts(
      [
        {
          business_date: "2026-12-04",
          payment_mode_id: "upi",
          is_cash_like: false,
          money_in: 100,
          tip_amount: 0,
        },
        {
          business_date: "2026-12-04",
          payment_mode_id: "cash",
          is_cash_like: true,
          money_in: -300,
          tip_amount: 0,
        },
      ],
      modes,
      "2026-12-04",
    );
    const { container } = render(
      <MoneyChartsPanel charts={net} currency="INR" customerPlural="Customers" />,
    );
    expect(container.querySelector(".money-ring")).toBeNull();
  });

  it("says so plainly when there is nothing to draw, or the read failed", () => {
    const empty = buildMoneyCharts([], modes, "2026-12-04");
    const { rerender } = render(
      <MoneyChartsPanel charts={empty} currency="INR" customerPlural="Customers" />,
    );
    expect(screen.getAllByText("No money came in during the last 14 days.")).toHaveLength(2);
    rerender(<MoneyChartsPanel charts={null} currency="INR" customerPlural="Customers" />);
    expect(screen.getByRole("status").textContent).toMatch(/could not be loaded/);
  });

  it("on the cash overview: nothing removed, and a branch change reloads the pictures too", async () => {
    const load = vi.fn(async () => overview);
    const reload = vi.fn(async () => buildMoneyCharts([], modes, "2026-12-04"));
    render(
      <CashOverviewScreen
        initial={overview}
        currency="INR"
        charts={charts}
        customerPlural="Patients"
        actions={{ load, reverse: vi.fn(), charts: reload }}
      />,
    );
    for (const text of ["Staff cash in hand", "Staff", "External drivers", "Recent handovers"]) {
      expect(screen.getAllByText(text).length).toBeGreaterThan(0);
    }
    expect(screen.getByRole("heading", { name: "How patients paid" })).toBeTruthy();
    await act(async () => {
      fireEvent.change(screen.getByRole("combobox"), { target: { value: "b2" } });
    });
    expect(load).toHaveBeenCalledWith("b2");
    expect(reload).toHaveBeenCalledWith("b2");
    expect(screen.getAllByText("No money came in during the last 14 days.")).toHaveLength(2);
  });

  it("without pictures passed in, the overview looks as it did before", () => {
    render(
      <CashOverviewScreen
        initial={overview}
        currency="INR"
        actions={{ load: vi.fn(), reverse: vi.fn() }}
      />,
    );
    expect(screen.queryByText("Each day")).toBeNull();
  });
});

describe("short money and dates (same on server and browser)", () => {
  it("writes Indian units for rupees and K/M/B otherwise", async () => {
    const { compactMoney } = await import("./components/MoneyCharts");
    expect(compactMoney(0, "INR")).toBe("₹0");
    expect(compactMoney(37500, "INR")).toBe("₹37.5K");
    expect(compactMoney(50000, "INR")).toBe("₹50K");
    expect(compactMoney(520000, "INR")).toBe("₹5.2L");
    expect(compactMoney(12000000, "INR")).toBe("₹1.2Cr");
    expect(compactMoney(2500000, "USD")).toBe("$2.5M");
    expect(compactMoney(99999, "INR")).toBe("₹1L");
    expect(compactMoney(999, "INR")).toBe("₹1K");
    expect(compactMoney(1200, "AED")).toBe("AED 1.2K");
  });
});
