import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { act, fireEvent, render, screen } from "@testing-library/react";
import { CalculatorScreen } from "./components/CalculatorScreen";
import { CalculatorSwitch } from "./components/CalculatorSwitch";
import type { CalcOptions, Month, Plan } from "./model";

// What a person types and presses on the calculator: one question for the server per pause in the
// typing, none for a wrong amount, and a jump on the slider that never leaves the plan's range.

const id = (n: number) => `00000000-0000-4000-8000-${String(n).padStart(12, "0")}`;
const month = (over: Partial<Month> = {}): Month => ({
  rule_id: id(1),
  workspace_id: id(10),
  max: 4,
  curve: [0, 20, 40, 80, 120],
  per_job: [20, 20, 40, 40],
  levels: [
    { from_job: 1, tier: 1, per_job: 20 },
    { from_job: 3, tier: 2, per_job: 40 },
  ],
  avg_sale: 1200,
  needs_sale: true,
  is_mine: true,
  jobs_this_month: 0,
  ...over,
});
const plan: Plan = {
  rule_id: id(1),
  name: "Share of sales",
  basis: "percent_of_sales",
  who_earns: "job_team",
  percent: 2,
  flat_amount: null,
  tier_measure: "jobs_this_month",
  tiers: [],
  needs_sale: true,
  is_mine: true,
  jobs_this_month: 0,
  recent_jobs: 0,
  avg_sale: 1200,
};
const second = { ...plan, rule_id: id(2), name: "Second plan" };
const options: CalcOptions = {
  is_on: true,
  is_manager: false,
  departments: [{ id: id(10), name: "Lab", plans: [plan, second] }],
};
const show = (
  loadMonth = vi.fn(),
  over: Partial<CalcOptions> = {},
  first: Month | null = month(),
) => {
  render(
    <CalculatorScreen
      options={{ ...options, ...over }}
      initialMonth={first}
      currency="INR"
      dayOfMonth={1}
      daysInMonth={30}
      loadMonth={loadMonth}
      settingsHref="/settings/incentive-calculator"
    />,
  );
  return loadMonth;
};
const yes = (over: Partial<Month> = {}) =>
  vi.fn(async () => ({ ok: true as const, data: month(over) }));
const wait = (ms: number) => act(async () => void (await vi.advanceTimersByTimeAsync(ms)));
const average = () => screen.getByLabelText<HTMLInputElement>(/Average sale per job/);
const typeAverage = (value: string) => fireEvent.change(average(), { target: { value } });
const slider = () => screen.getByLabelText<HTMLInputElement>(/Jobs this month/);

beforeEach(() => void vi.useFakeTimers());
afterEach(() => void vi.useRealTimers());

describe("the average sale", () => {
  it("is asked about once, after the person stops typing", async () => {
    const ask = show(yes({ avg_sale: 500 }));
    for (const v of ["5", "50", "500"]) {
      typeAverage(v);
      await wait(200);
    }
    expect(ask).not.toHaveBeenCalled();
    await wait(300);
    expect(ask.mock.calls).toEqual([[{ ruleId: id(1), workspaceId: id(10), avgSale: "500" }]]);
  });

  it("is not asked about while it is no amount, and the box says what is wrong", async () => {
    const ask = show(yes());
    typeAverage("12.345");
    await wait(1000);
    expect(ask).not.toHaveBeenCalled();
    expect(average().getAttribute("aria-invalid")).toBe("true");
    expect(screen.getByText("Type an amount with at most two decimals.")).toBeTruthy();
  });

  it("is not asked about again when it is the one already shown", async () => {
    const ask = show(yes());
    typeAverage("1,200");
    await wait(1000);
    expect(ask).not.toHaveBeenCalled();
  });

  it("a slow answer for an amount typed before never stands under the one in the box", async () => {
    let answer: (r: unknown) => void = () => {};
    show(vi.fn(() => new Promise((r) => (answer = r))) as never);
    fireEvent.change(slider(), { target: { value: "4" } });
    typeAverage("500");
    await wait(500);
    // Back to the amount whose figures are on screen: nothing new is asked, so nothing may change.
    typeAverage("1200");
    await act(async () =>
      answer({ ok: true, data: month({ avg_sale: 500, curve: [0, 1, 2, 3, 4] }) }),
    );
    await wait(1000);
    expect(average().value).toBe("1200");
    expect(screen.getByTestId("ic-incentive").textContent).toBe("₹120");
    expect(document.querySelector(".ic-screen")!.getAttribute("aria-busy")).toBe("false");
  });

  it("the old plan's amount typed while another plan is on its way is asked for that plan", async () => {
    const ask = show(vi.fn(() => new Promise(() => {})) as never);
    fireEvent.click(screen.getByRole("button", { name: "Second plan" }));
    typeAverage("1200");
    await wait(500);
    expect(ask).toHaveBeenLastCalledWith({
      ruleId: id(2),
      workspaceId: id(10),
      avgSale: "1200",
    });
  });

  /** A server that takes 800 ms: the second plan pays 5 a job, an asked amount changes the average. */
  const slow = () =>
    vi.fn(async (q: { ruleId: string; avgSale: string }) => {
      await new Promise((r) => setTimeout(r, 800));
      const own = q.ruleId === id(2) ? { rule_id: id(2), curve: [0, 5, 10, 15, 20] } : {};
      return { ok: true as const, data: month({ ...own, avg_sale: Number(q.avgSale || 300) }) };
    });
  const isBusy = () => document.querySelector(".ic-screen")!.getAttribute("aria-busy");

  it("an amount left unfinished ends the wait and keeps the figures on screen", async () => {
    const ask = show(slow() as never);
    fireEvent.change(slider(), { target: { value: "4" } });
    typeAverage("500");
    await wait(500);
    typeAverage("5000");
    await wait(100);
    typeAverage("5000.");
    expect(isBusy()).toBe("false");
    await wait(3000);
    expect(ask).toHaveBeenCalledTimes(1);
    expect(screen.getByTestId("ic-incentive").textContent).toBe("₹120");
    expect(average().value).toBe("5000.");
  });

  it("an amount left unfinished while another plan is on its way still brings that plan", async () => {
    const ask = show(slow() as never);
    fireEvent.click(screen.getByRole("button", { name: "Second plan" }));
    await wait(200);
    typeAverage("5000");
    await wait(100);
    typeAverage("5000.");
    await wait(3000);
    // The second plan's own month, never the first plan's under its name, and the box as typed.
    expect(ask).toHaveBeenLastCalledWith({ ruleId: id(2), workspaceId: id(10), avgSale: "" });
    fireEvent.change(slider(), { target: { value: "4" } });
    await wait(1000);
    expect(screen.getByTestId("ic-incentive").textContent).toBe("₹20");
    expect(isBusy()).toBe("false");
    expect(average().value).toBe("5000.");
    typeAverage("5000.5");
    await wait(3000);
    expect(ask).toHaveBeenLastCalledWith({
      ruleId: id(2),
      workspaceId: id(10),
      avgSale: "5000.5",
    });
  });

  it("a plan that cannot be opened shows no figures: not those of the plan before, and no zero", async () => {
    const ask = show(
      vi
        .fn()
        .mockResolvedValueOnce({ ok: false, errors: ["failed"] })
        .mockResolvedValueOnce({
          ok: true,
          data: month({ rule_id: id(2), curve: [0, 5, 10, 15, 20] }),
        }),
    );
    fireEvent.change(slider(), { target: { value: "4" } });
    const second = screen.getByRole("button", { name: "Second plan" });
    fireEvent.click(second);
    await wait(1000);
    expect(screen.getByRole("alert").textContent).toBe("Something went wrong. Try again.");
    expect(screen.queryByText(/₹/)).toBeNull();
    // Pressed once more it is asked again, and its figures stand there.
    fireEvent.click(second);
    await wait(1000);
    expect(ask).toHaveBeenCalledTimes(2);
    expect(screen.queryByRole("alert")).toBeNull();
    fireEvent.change(slider(), { target: { value: "4" } });
    await wait(1000);
    expect(screen.getByTestId("ic-incentive").textContent).toBe("₹20");
  });

  it("says so when the first plan could not be opened with the page", () => {
    show(vi.fn(), {}, null);
    expect(screen.getByRole("alert").textContent).toBe("Something went wrong. Try again.");
    expect(screen.queryByText(/₹/)).toBeNull();
    expect(screen.getByRole("button", { name: "Share of sales" })).toBeTruthy();
  });

  it("changes the figures and not the number of jobs that was chosen", async () => {
    show(yes({ avg_sale: 500, curve: [0, 1, 2, 3, 4] }));
    fireEvent.change(slider(), { target: { value: "2" } });
    typeAverage("500");
    await wait(500);
    expect(slider().value).toBe("2");
    await wait(1000);
    expect(screen.getByTestId("ic-incentive").textContent).toBe("₹2");
    // The box keeps what was typed, whatever average comes back with the figures.
    typeAverage("600");
    await wait(500);
    expect(average().value).toBe("600");
  });

  it("goes back to the person's own average when the box is emptied", async () => {
    const ask = show(yes({ avg_sale: 900 }));
    typeAverage("");
    await wait(500);
    expect(ask).toHaveBeenCalledWith({ ruleId: id(1), workspaceId: id(10), avgSale: "" });
    expect(average().value).toBe("900");
  });

  it("keeps the figures that were there when the server refuses or does not answer", async () => {
    const ask = show(
      vi
        .fn()
        .mockResolvedValueOnce({ ok: false, errors: ["plan_not_found"] })
        .mockRejectedValueOnce(new TypeError("Failed to fetch"))
        .mockResolvedValueOnce({ ok: true, data: month({ avg_sale: 700 }) }),
    );
    fireEvent.change(slider(), { target: { value: "4" } });
    typeAverage("500");
    await wait(500);
    expect(screen.getByRole("alert").textContent).toMatch(/no longer one of yours/);
    typeAverage("600");
    await wait(500);
    expect(screen.getByRole("alert").textContent).toBe("Something went wrong. Try again.");
    await wait(1000);
    expect(screen.getByTestId("ic-incentive").textContent).toBe("₹120");
    typeAverage("700");
    await wait(500);
    expect(ask).toHaveBeenCalledTimes(3);
    expect(screen.queryByRole("alert")).toBeNull();
  });
});

describe("the number of jobs", () => {
  it("moves by one, never below nothing and never above the plan's month", () => {
    show();
    const press = (name: string) => fireEvent.click(screen.getByRole("button", { name }));
    const off = (name: string) => screen.getByRole("button", { name }).matches(":disabled");
    fireEvent.change(slider(), { target: { value: "1" } });
    press("One job fewer");
    expect(slider().value).toBe("0");
    expect(off("One job fewer")).toBe(true);
    fireEvent.change(slider(), { target: { value: "3" } });
    press("One job more");
    expect(slider().value).toBe("4");
    expect(off("One job more")).toBe(true);
  });

  it("jumps to the next level, or to the bar that is pressed", () => {
    show();
    fireEvent.change(slider(), { target: { value: "1" } });
    fireEvent.click(screen.getByRole("button", { name: "Show me 3 jobs" }));
    expect(slider().value).toBe("3");
    const bars = document.querySelectorAll('.ic-chart__svg rect[fill="transparent"]');
    fireEvent.mouseEnter(bars[3]!);
    // Pointing only reads the bar: the choice stays.
    expect(screen.getByText("4 jobs: ₹120")).toBeTruthy();
    expect(slider().value).toBe("3");
    fireEvent.mouseLeave(document.querySelector(".ic-chart__svg")!);
    expect(screen.getByText("3 jobs: ₹80")).toBeTruthy();
    fireEvent.click(bars[1]!);
    expect(slider().value).toBe("2");
  });

  it("another plan starts from the person's own average again", async () => {
    const ask = show(yes({ rule_id: id(2), avg_sale: 300, max: 2, curve: [0, 5, 10] }));
    typeAverage("999");
    fireEvent.click(screen.getByRole("button", { name: "Second plan" }));
    await wait(1000);
    // The amount typed for the first plan is not asked about under the second.
    expect(ask.mock.calls).toEqual([[{ ruleId: id(2), workspaceId: id(10), avgSale: "" }]]);
    expect(average().value).toBe("300");
  });
});

describe("the company's switch", () => {
  it("off: a manager still sees it, with a note and the way to Settings", () => {
    show(vi.fn(), { is_on: false, is_manager: true });
    expect(screen.getByRole("note").textContent).toMatch(/your staff cannot open/);
    expect(screen.getByRole("link").getAttribute("href")).toBe("/settings/incentive-calculator");
  });

  const flip = () =>
    act(async () => {
      fireEvent.click(screen.getByRole("switch"));
    });
  const isOn = () => screen.getByRole("switch").getAttribute("aria-checked");

  it("stands where the database says, not where it was pressed", async () => {
    const save = vi.fn(async () => ({ ok: true as const, data: { is_on: false } }));
    render(<CalculatorSwitch initial={false} save={save} />);
    await flip();
    expect(save).toHaveBeenCalledWith(true, expect.any(String));
    expect(isOn()).toBe("false");
  });
  it.each([
    ["refused", async () => ({ ok: false as const, errors: ["not_allowed" as const] })],
    ["unanswered", async () => Promise.reject(new TypeError("Failed to fetch"))],
  ])("stays as it was when the change is %s, and says so", async (_name, answer) => {
    render(<CalculatorSwitch initial save={vi.fn(answer)} />);
    await flip();
    expect(isOn()).toBe("true");
    expect(screen.getByRole("status").textContent).toBe("Not saved. Try again.");
  });
  it("cannot be moved by anybody but the Owner", async () => {
    const save = vi.fn();
    render(<CalculatorSwitch initial disabled save={save} />);
    await flip();
    expect(save).not.toHaveBeenCalled();
  });
});
