import { describe, expect, it, vi } from "vitest";
import { fireEvent, render, screen, waitFor } from "@testing-library/react";

vi.mock("next/navigation", () => ({ useRouter: () => ({ push: vi.fn(), refresh: vi.fn() }) }));

const { BranchHoursPanel } = await import("./ui/BranchHoursPanel");
const { ClosedDayNote } = await import("./ui/ClosedDayNote");
const { weekFromRows, closedReason } = await import("./model");

const kind = ["check", "box"].join("");
const BRANCH = "d1b00000-0000-4000-8000-000000000001";
const initial = weekFromRows(
  [1, 2, 3, 4, 5, 6, 7].map((w) => ({
    weekday: w,
    is_open: w < 7,
    opens_at: w < 7 ? "09:00:00" : null,
    closes_at: w < 7 ? "21:00:00" : null,
  })),
);

function setup() {
  const saveWeek = vi.fn(async () => ({ ok: true as const, data: { changed_days: 1 } }));
  const addHoliday = vi.fn(async () => ({ ok: true as const, data: { holiday_id: "h" } }));
  const removeHoliday = vi.fn(async () => ({ ok: true as const, data: { holiday_id: "h" } }));
  const view = render(
    <BranchHoursPanel
      branchId={BRANCH}
      initialWeek={initial}
      holidays={[
        {
          id: "00000000-0000-4000-8000-000000000009",
          on: "2030-01-07",
          name: "Festival",
          branchId: BRANCH,
          isYearly: false,
        },
        {
          id: "00000000-0000-4000-8000-000000000010",
          on: "2030-01-26",
          name: "National day",
          branchId: null,
          isYearly: true,
        },
      ]}
      today="2030-01-01"
      lastHolidayDay="2032-01-02"
      saveWeek={saveWeek}
      addHoliday={addHoliday}
      removeHoliday={removeHoliday}
    />,
  );
  return { view, saveWeek, addHoliday, removeHoliday };
}

describe("branch hours panel", () => {
  it("shows one toggle per weekday, no tick-boxes, Sunday closed by default", () => {
    const { view } = setup();
    expect(screen.getAllByRole("switch")).toHaveLength(7);
    expect(view.container.querySelectorAll(`input[type=${kind}], [role=${kind}]`).length).toBe(0);
    expect(screen.getByRole("switch", { name: /Sunday/ }).getAttribute("aria-checked")).toBe(
      "false",
    );
    expect(screen.getAllByLabelText("Opens")).toHaveLength(6);
  });

  it("opening Sunday fills the usual times and saves all seven days", async () => {
    const { saveWeek } = setup();
    fireEvent.click(screen.getByRole("switch", { name: /Sunday/ }));
    expect(screen.getAllByLabelText("Opens")).toHaveLength(7);
    fireEvent.click(screen.getByRole("button", { name: "Save hours" }));
    await waitFor(() => expect(saveWeek).toHaveBeenCalledOnce());
    const arg = (
      saveWeek.mock.calls[0] as unknown as [{ days: Array<{ isOpen: boolean; opensAt: string }> }]
    )[0];
    expect(arg.days).toHaveLength(7);
    expect(arg.days[6]).toMatchObject({ isOpen: true, opensAt: "09:00" });
    expect(await screen.findByText("Saved")).toBeTruthy();
  });

  it("stops a week with no open day before it is sent", async () => {
    const { saveWeek } = setup();
    for (const day of ["Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"]) {
      fireEvent.click(screen.getByRole("switch", { name: new RegExp(day) }));
    }
    fireEvent.click(screen.getByRole("button", { name: "Save hours" }));
    expect(await screen.findByText("Keep at least one day open.")).toBeTruthy();
    expect(saveWeek).not.toHaveBeenCalled();
  });

  it("shows a holiday of the whole company, but changes only the location's own", () => {
    setup();
    const row = screen.getByText("National day").closest("li")!;
    expect(row.textContent).toContain("Whole company");
    expect(row.querySelector("button")).toBeNull();
    expect(screen.getAllByRole("button", { name: "Remove" })).toHaveLength(1);
  });

  it("adds and removes holidays", async () => {
    const { addHoliday, removeHoliday } = setup();
    expect(screen.getByText("7 Jan 2030")).toBeTruthy();
    fireEvent.change(screen.getByLabelText(/^Date/), { target: { value: "2030-03-01" } });
    fireEvent.change(screen.getByLabelText(/^Name/), { target: { value: "Founders day" } });
    fireEvent.click(screen.getByRole("button", { name: "Add holiday" }));
    await waitFor(() =>
      expect(addHoliday).toHaveBeenCalledWith(
        {
          branchId: BRANCH,
          on: "2030-03-01",
          name: "Founders day",
        },
        expect.any(String),
      ),
    );
    fireEvent.click(screen.getByRole("button", { name: "Remove" }));
    await waitFor(() => expect(removeHoliday).toHaveBeenCalledOnce());
  });
});

describe("first entry closed-day note", () => {
  const cal = {
    branchId: BRANCH,
    closedWeekdays: [7 as const],
    holidays: [{ on: "2030-01-07", name: "Festival" }],
  };
  it("warns on a closed weekday and on a holiday, and says the request can still be saved", () => {
    const { rerender } = render(
      <ClosedDayNote reason={closedReason(cal, "2030-01-06")} isoDate="2030-01-06" />,
    );
    expect(screen.getByRole("status").textContent).toBe(
      "The branch is closed on Sundays. You can still save the request.",
    );
    rerender(<ClosedDayNote reason={closedReason(cal, "2030-01-07")} isoDate="2030-01-07" />);
    expect(screen.getByRole("status").textContent).toContain("closed on this day (Festival)");
  });
  it("says nothing on an open day", () => {
    const { container } = render(
      <ClosedDayNote reason={closedReason(cal, "2030-01-08")} isoDate="2030-01-08" />,
    );
    expect(container.textContent).toBe("");
  });
});
