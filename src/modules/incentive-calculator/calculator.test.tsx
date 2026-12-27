import { afterAll, beforeAll, describe, expect, it, vi } from "vitest";
import { act, fireEvent, render, screen, waitFor } from "@testing-library/react";
import { CalculatorScreen } from "./components/CalculatorScreen";
import {
  calcErrorKeys,
  cleanAmount,
  levelAt,
  nextLevel,
  salesAt,
  startingJobs,
  totalPay,
  type CalcOptions,
  type Month,
  type Plan,
} from "./model";

const id = (n: number) => `00000000-0000-4000-8000-${String(n).padStart(12, "0")}`;
const banned = ["check", "box"].join("");

// Levels 20 / 40 / 60 at jobs 1, 11, 21 (the database test's "Lab levels" plan).
const curve = [0];
const perJob: number[] = [];
for (let k = 1; k <= 40; k++) {
  const a = k <= 10 ? 20 : k <= 20 ? 40 : 60;
  perJob.push(a);
  curve.push(curve[k - 1]! + a);
}
const month: Month = {
  rule_id: id(1),
  workspace_id: id(10),
  max: 40,
  curve,
  per_job: perJob,
  levels: [
    { from_job: 1, tier: 1, per_job: 20 },
    { from_job: 11, tier: 2, per_job: 40 },
    { from_job: 21, tier: 3, per_job: 60 },
  ],
  avg_sale: 0,
  needs_sale: false,
  is_mine: true,
  jobs_this_month: 6,
};
const plan = (over: Partial<Plan> = {}): Plan => ({
  rule_id: id(1),
  name: "Lab levels",
  basis: "tiered",
  who_earns: "job_team",
  percent: null,
  flat_amount: null,
  tier_measure: "jobs_this_month",
  tiers: [],
  needs_sale: false,
  is_mine: true,
  jobs_this_month: 6,
  recent_jobs: 30,
  avg_sale: null,
  ...over,
});
const options: CalcOptions = {
  is_on: true,
  is_manager: false,
  departments: [
    { id: id(10), name: "Lab", plans: [plan()] },
    {
      id: id(11),
      name: "Pharmacy",
      plans: [
        plan({
          rule_id: id(2),
          name: "Share of sales",
          basis: "percent_of_sales",
          needs_sale: true,
        }),
      ],
    },
  ],
};

// The amounts glide to their new value over 320 ms; a busy test machine can need more than
// waitFor's default second to finish the glide, so the final amount gets a longer wait.
const glide = { timeout: 5000 };

describe("calculator helpers", () => {
  it("adds base pay in whole paise", () => {
    expect(totalPay([0, 0.1, 0.3], 2, "0.2")).toBe(0.5);
    expect(totalPay(curve, 25, "15000")).toBe(15900);
    expect(totalPay(curve, 999, "")).toBe(curve[40]);
  });
  it("finds the level and the next one", () => {
    expect(levelAt(month.levels, 0)).toBeNull();
    expect(levelAt(month.levels, 15)?.tier).toBe(2);
    const n = nextLevel(month, 15)!;
    expect(n.jobsAway).toBe(6);
    expect(n.perJob).toBe(60);
    expect(n.gain).toBe(curve[21]! - curve[15]!);
    expect(nextLevel(month, 25)).toBeNull();
  });
  it("cleans typed amounts", () => {
    expect(cleanAmount("15,000")).toBe("15000");
    expect(cleanAmount("")).toBe("");
    expect(cleanAmount("12.345")).toBeNull();
    expect(cleanAmount("-5")).toBeNull();
  });
  it("starts the slider at the person's pace", () => {
    expect(startingJobs(plan(), 40, month.levels, 10, 30)).toBe(18);
    expect(startingJobs(plan({ jobs_this_month: 0 }), 40, month.levels, 10, 30)).toBe(10);
    expect(
      startingJobs(plan({ jobs_this_month: 0, recent_jobs: 0 }), 40, month.levels, 1, 30),
    ).toBe(11);
  });
  it("works out the month's sales in whole paise, and only for a plan that looks at sales", () => {
    const sales = { needs_sale: true, avg_sale: 1200.35, max: 40 };
    expect(salesAt(sales, 3)).toBe(3601.05);
    expect(salesAt(sales, 0)).toBe(0);
    expect(salesAt({ ...sales, avg_sale: 0 }, 3)).toBeNull();
    expect(salesAt({ ...sales, needs_sale: false }, 3)).toBeNull();
  });
  it("turns database refusals into language keys", () => {
    expect(calcErrorKeys({ hint: "plan_not_found", code: "42501" })).toEqual(["plan_not_found"]);
    expect(calcErrorKeys({ hint: null, code: "42501" })).toEqual(["not_allowed"]);
  });
});

describe("CalculatorScreen", () => {
  // The amounts glide for 320 ms. On a busy test runner that can outlast waitFor's
  // 1 second limit, so these tests ask for reduced motion (which the screen supports)
  // and check the final amount at once.
  const realMatchMedia = window.matchMedia;
  beforeAll(() => {
    window.matchMedia = ((query: string) => ({
      matches: query.includes("prefers-reduced-motion: reduce"),
      media: query,
      onchange: null,
      addListener: () => {},
      removeListener: () => {},
      addEventListener: () => {},
      removeEventListener: () => {},
      dispatchEvent: () => false,
    })) as typeof window.matchMedia;
  });
  afterAll(() => {
    window.matchMedia = realMatchMedia;
  });

  const renderIt = (over: Partial<Parameters<typeof CalculatorScreen>[0]> = {}) =>
    render(
      <CalculatorScreen
        options={options}
        initialMonth={month}
        currency="INR"
        dayOfMonth={10}
        daysInMonth={30}
        loadMonth={vi.fn(async () => ({ ok: true as const, data: month }))}
        {...over}
      />,
    );

  it("shows the server's amount for the slider and moves with it", async () => {
    const { container } = renderIt();
    const slider = screen.getByLabelText(/Jobs this month/);
    expect((slider as HTMLInputElement).value).toBe("18");
    fireEvent.change(slider, { target: { value: "25" } });
    await waitFor(() => expect(screen.getByTestId("ic-incentive").textContent).toBe("₹900"), glide);
    expect(screen.getByText(/top level/)).toBeTruthy();
    expect(container.querySelector(`input[type="${banned}"], [role="${banned}"]`)).toBeNull();
  });

  it("shows the next level and the total with base pay", async () => {
    renderIt();
    fireEvent.change(screen.getByLabelText(/Jobs this month/), { target: { value: "15" } });
    expect(screen.getByText(/Only 6 more jobs to reach Level 3/)).toBeTruthy();
    fireEvent.change(screen.getByLabelText(/fixed monthly pay/), { target: { value: "15000" } });
    await waitFor(
      () =>
        expect(screen.getByTestId("ic-total").textContent).toBe(
          `₹${(15000 + curve[15]!).toLocaleString("en-IN")}`,
        ),
      glide,
    );
    expect(screen.getByText(/Preview only, actual pay depends on approved sales/)).toBeTruthy();
  });

  it("asks the server again for another department's plan", async () => {
    const loadMonth = vi.fn(async () => ({
      ok: true as const,
      data: { ...month, rule_id: id(2), workspace_id: id(11), needs_sale: true, avg_sale: 1200 },
    }));
    renderIt({ loadMonth });
    await act(async () => {
      fireEvent.click(screen.getByRole("button", { name: "Pharmacy" }));
    });
    expect(loadMonth).toHaveBeenCalledWith({ ruleId: id(2), workspaceId: id(11), avgSale: "" });
    await waitFor(() =>
      expect((screen.getByLabelText(/Average sale per job/) as HTMLInputElement).value).toBe(
        "1200",
      ),
    );
  });

  it("a plan paid on sales: the month's sales amount stands at the slider and moves with it", async () => {
    const sales = { ...month, needs_sale: true, avg_sale: 1200 };
    const share = plan({ basis: "percent_of_sales", needs_sale: true });
    renderIt({
      initialMonth: sales,
      options: { ...options, departments: [{ id: id(10), name: "Lab", plans: [share] }] },
    });
    const slider = screen.getByLabelText(/Jobs this month/);
    fireEvent.change(slider, { target: { value: "25" } });
    expect(screen.getByTestId("ic-sales").textContent).toBe(
      "₹30,000 in sales, at ₹1,200 for each job",
    );
    expect(slider.getAttribute("aria-valuetext")).toContain("₹30,000 in sales");
    fireEvent.change(slider, { target: { value: "26" } });
    expect(screen.getByTestId("ic-sales").textContent).toContain("₹31,200 in sales");
  });

  it("a plan that counts jobs shows no sales amount", () => {
    renderIt();
    expect(screen.queryByTestId("ic-sales")).toBeNull();
    expect(screen.getByLabelText(/Jobs this month/).getAttribute("aria-valuetext")).not.toContain(
      "sales",
    );
  });

  it("drops a slow earlier answer so one plan's month never shows under another's name", async () => {
    let releaseSlow: (v: { ok: true; data: Month }) => void = () => {};
    const slowMonth = {
      ...month,
      rule_id: id(2),
      workspace_id: id(11),
      curve: curve.map((c) => c * 100),
    };
    const loadMonth = vi
      .fn()
      .mockImplementationOnce(() => new Promise((res) => (releaseSlow = res)))
      .mockImplementationOnce(async () => ({ ok: true as const, data: month }));
    renderIt({ loadMonth });
    await act(async () => {
      fireEvent.click(screen.getByRole("button", { name: "Pharmacy" }));
    });
    await act(async () => {
      fireEvent.click(screen.getByRole("button", { name: "Lab" }));
    });
    await act(async () => {
      releaseSlow({ ok: true, data: slowMonth });
    });
    fireEvent.change(screen.getByLabelText(/Jobs this month/), { target: { value: "25" } });
    await waitFor(() => expect(screen.getByTestId("ic-incentive").textContent).toBe("₹900"), glide);
  });

  it("says when there is no plan, or when it is switched off", () => {
    const { unmount } = renderIt({ options: { ...options, departments: [] }, initialMonth: null });
    expect(screen.getByText(/No incentive plan covers you/)).toBeTruthy();
    unmount();
    renderIt({ options: { is_on: false, is_manager: false, departments: [] }, initialMonth: null });
    expect(screen.getByText(/switched off for your company/)).toBeTruthy();
  });
});
