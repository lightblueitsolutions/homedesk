import { readFileSync } from "node:fs";
import { beforeEach, describe, expect, it, vi } from "vitest";
import { cleanup, fireEvent, render, screen, waitFor, within } from "@testing-library/react";

const push = vi.fn();
const refresh = vi.fn();
vi.mock("next/navigation", () => ({ useRouter: () => ({ push, refresh }) }));

const { draftProblems, holidaysBetween, readHolidayFile, repeatInYear } =
  await import("./holidays");
const { CompanyHolidaysScreen } = await import("./ui/CompanyHolidaysScreen");

const row = (
  id: string,
  on: string,
  name: string,
  more: Partial<Parameters<typeof holidaysBetween>[0][number]> = {},
) => ({ id, branchId: null, on, name, isYearly: false, endsOn: null, ...more });

describe("the holidays between two days (DL-5868)", () => {
  const list = [
    row("a", "2026-08-15", "National day", { isYearly: true }),
    row("b", "2027-03-10", "Festival"),
    row("c", "2025-05-01", "Old day", { isYearly: true, endsOn: "2026-12-26" }),
    row("d", "2028-02-29", "Leap day", { isYearly: true }),
  ];
  const days = (from: string, to: string) =>
    holidaysBetween(list, from, to).map((h) => `${h.on} ${h.name}`);
  it("brings a yearly one back every year from its first day until it was ended", () => {
    expect(days("2025-01-01", "2025-12-31")).toEqual(["2025-05-01 Old day"]);
    expect(days("2026-01-01", "2026-12-31")).toEqual([
      "2026-05-01 Old day",
      "2026-08-15 National day",
    ]);
    expect(days("2027-01-01", "2028-12-31")).toEqual([
      "2027-03-10 Festival",
      "2027-08-15 National day",
      "2028-02-29 Leap day",
      "2028-08-15 National day",
    ]);
  });
});

describe("last year's holidays for another year", () => {
  it("moves the single days, and leaves out yearly, past and taken ones", () => {
    const list = [
      row("a", "2026-01-26", "Yearly", { isYearly: true }),
      row("b", "2026-02-01", "Past next year"),
      row("c", "2026-09-05", "Harvest"),
      row("d", "2026-10-20", "Taken"),
      row("e", "2026-11-01", "One location", { branchId: "x" }),
    ];
    expect(repeatInYear(list, 2027, "2027-03-01", new Set(["2027-10-20"]))).toEqual([
      { on: "2027-09-05", name: "Harvest", isYearly: false },
    ]);
  });
});

describe("a file with holidays", () => {
  it("reads date, name and every year, with or without a first line of names", () => {
    const wanted = [
      { on: "2027-01-26", name: "National day", isYearly: true },
      { on: "2027-09-05", name: "Harvest, first day", isYearly: false },
    ];
    expect(
      readHolidayFile(
        'Date,Name,Every year\n26/01/2027,National day,Yes\n05/09/2027,"Harvest, first day",\n',
        "DD/MM/YYYY",
      ),
    ).toEqual({ rows: wanted, wrong: [] });
    expect(
      readHolidayFile(
        '2027-01-26,National day,y\n2027-09-05,"Harvest, first day",no',
        "MM/DD/YYYY",
      ),
    ).toEqual({ rows: wanted, wrong: [] });
    expect(readHolidayFile("09/05/2027,Harvest", "MM/DD/YYYY").rows[0]?.on).toBe("2027-09-05");
  });
  it("does not guess day or month where the company writes the year first", () => {
    expect(readHolidayFile("05/09/2027,Harvest\n2027/09/05,Harvest", "YYYY-MM-DD")).toEqual({
      rows: [{ on: "2027-09-05", name: "Harvest", isYearly: false }],
      wrong: [1],
    });
  });
  it("reads a date with the name of the month, as its own hint asks for", () => {
    const wanted = [{ on: "2027-01-26", name: "National day", isYearly: false }];
    for (const text of ["26 Jan 2027,National day", "26-January-2027,National day"])
      expect(readHolidayFile(text, "D MMM YYYY")).toEqual({ rows: wanted, wrong: [] });
    expect(readHolidayFile("26 Foo 2027,National day", "D MMM YYYY").wrong).toEqual([1]);
  });
  it("reads a file with semicolons, as spreadsheets in many countries save it", () => {
    expect(
      readHolidayFile('Date;Name;Every year\n26/01/2027;"National day, first";yes', "DD/MM/YYYY"),
    ).toEqual({
      rows: [{ on: "2027-01-26", name: "National day, first", isYearly: true }],
      wrong: [],
    });
  });
  it("counts empty lines, so that the numbers are those of the file", () => {
    expect(readHolidayFile("Date,Name\n\n26/01/2027,Fine\n,,\nsoon,Later\n", "DD/MM/YYYY")).toEqual(
      {
        rows: [{ on: "2027-01-26", name: "Fine", isYearly: false }],
        wrong: [5],
      },
    );
  });
  it("names the lines it cannot read, and never guesses", () => {
    expect(
      readHolidayFile("Date,Name\n31/02/2027,Never\n05/09/2027,\nsoon,Later", "DD/MM/YYYY"),
    ).toEqual({ rows: [], wrong: [2, 3, 4] });
  });
});

describe("what is wrong with rows to add", () => {
  it("answers for each row", () => {
    const d = (on: string, name: string) => ({ on, name, isYearly: false });
    expect(
      draftProblems(
        [
          d("2027-05-01", "Fine"),
          d("", "x"),
          d("2027-05-02", " "),
          d("2026-01-01", "Past"),
          d("2027-05-01", "Twice"),
          d("2027-06-01", "Taken"),
        ],
        { today: "2027-01-01", last: "2029-01-01", taken: new Set(["2027-06-01"]) },
      ),
    ).toEqual([
      null,
      "date_invalid",
      "holiday_name_invalid",
      "date_out_of_range",
      "holiday_exists",
      "holiday_exists",
    ]);
  });

  it("names the row of a day that a yearly one in the same list brings back already", () => {
    const y = (on: string, isYearly: boolean) => ({ on, name: "National day", isYearly });
    const limits = { today: "2027-01-01", last: "2029-01-01", taken: new Set<string>() };
    expect(draftProblems([y("2027-08-15", true), y("2028-08-15", false)], limits)).toEqual([
      null,
      "holiday_exists",
    ]);
    // The other way round both are saved: the yearly one begins before the single day was known.
    expect(draftProblems([y("2028-08-15", false), y("2027-08-15", true)], limits)).toEqual([
      null,
      null,
    ]);
    expect(draftProblems([y("2028-08-15", true), y("2027-08-15", false)], limits)).toEqual([
      null,
      null,
    ]);
  });
});

describe("the page Holidays", () => {
  const add = vi.fn(async () => ({ ok: true as const, data: { added: 1, booked: 0 } }));
  const remove = vi.fn(async () => ({ ok: true as const, data: { holiday_id: "b" } }));
  const holidays = [
    row("p", "2027-01-01", "New year"),
    row("b", "2027-03-10", "Festival"),
    row("a", "2026-08-15", "National day", { isYearly: true }),
    row("l", "2026-09-05", "Harvest"),
  ];
  const page = (canEdit = true, year = 2027) => (
    <CompanyHolidaysScreen
      holidays={holidays}
      year={year}
      today="2027-02-01"
      lastDay="2029-02-01"
      dateFormat="DD/MM/YYYY"
      canEdit={canEdit}
      add={add}
      remove={remove}
    />
  );
  const open = (canEdit = true) => render(page(canEdit));
  beforeEach(() => {
    cleanup();
    add.mockClear();
    remove.mockClear();
  });
  const listed = () =>
    within(screen.getByRole("list", { name: "Holidays in 2027" })).getAllByRole("listitem");

  it("shows the year in order; a past day has no button, a yearly one says so", () => {
    open();
    expect(listed().map((li) => li.textContent)).toEqual([
      expect.stringContaining("New year"),
      expect.stringContaining("Festival"),
      expect.stringContaining("National day"),
    ]);
    expect(within(listed()[0]!).queryByRole("button")).toBeNull();
    expect(
      within(listed()[1]!).getByRole("button", { name: /Remove holiday Festival/ }),
    ).toBeTruthy();
    expect(listed()[2]!.textContent).toContain("Every year");
  });
  it("adds several at once", async () => {
    open();
    fireEvent.change(screen.getByLabelText(/^Date/), { target: { value: "2027-05-01" } });
    fireEvent.change(screen.getByLabelText(/^Name/), { target: { value: "Spring day" } });
    fireEvent.click(screen.getByRole("switch", { name: "Every year" }));
    fireEvent.click(screen.getByRole("button", { name: "Add another day" }));
    expect(screen.getAllByLabelText(/^Date/)).toHaveLength(2);
    fireEvent.click(screen.getByRole("button", { name: "Save holidays" }));
    // The second row is still empty: nothing is sent until it is filled or taken out.
    expect((await screen.findByRole("alert")).textContent).toContain("Give the holiday date.");
    expect(add).not.toHaveBeenCalled();
    fireEvent.click(screen.getAllByRole("button", { name: /Take out/ })[1]!);
    fireEvent.click(screen.getByRole("button", { name: "Save holidays" }));
    await waitFor(() =>
      expect(add).toHaveBeenCalledWith(
        [{ on: "2027-05-01", name: "Spring day", isYearly: true }],
        expect.any(String),
      ),
    );
    await waitFor(() => expect(refresh).toHaveBeenCalled());
  });
  it("keeps what was typed when another year is chosen", () => {
    const { rerender } = open();
    fireEvent.change(screen.getByLabelText(/^Name/), { target: { value: "Spring day" } });
    rerender(page(true, 2028));
    expect((screen.getByLabelText(/^Name/) as HTMLInputElement).value).toBe("Spring day");
    // The page itself must not make the screen anew for each year.
    const source = readFileSync("src/app/(staff)/settings/holidays/page.tsx", "utf8");
    expect(source).not.toMatch(/key=\{/);
  });
  it("keeps what was typed while the save was running", async () => {
    let done: (answer: { ok: true; data: { added: number; booked: number } }) => void = () => {};
    add.mockImplementationOnce(() => new Promise((resolve) => (done = resolve)));
    open();
    fireEvent.change(screen.getByLabelText(/^Date/), { target: { value: "2027-05-01" } });
    fireEvent.change(screen.getByLabelText(/^Name/), { target: { value: "Spring day" } });
    fireEvent.click(screen.getByRole("button", { name: "Save holidays" }));
    await waitFor(() => expect(add).toHaveBeenCalled());
    fireEvent.click(screen.getByRole("button", { name: "Add another day" }));
    fireEvent.change(screen.getAllByLabelText(/^Name/)[1]!, { target: { value: "Late day" } });
    done({ ok: true, data: { added: 1, booked: 0 } });
    await waitFor(() => expect(screen.getAllByLabelText(/^Name/)).toHaveLength(1));
    expect((screen.getByLabelText(/^Name/) as HTMLInputElement).value).toBe("Late day");
  });
  it("copies last year's single days for a last look, and saves nothing by itself", () => {
    open();
    fireEvent.click(screen.getByRole("button", { name: "Copy from 2026" }));
    expect((screen.getByLabelText(/^Date/) as HTMLInputElement).value).toBe("2027-09-05");
    expect((screen.getByLabelText(/^Name/) as HTMLInputElement).value).toBe("Harvest");
    expect(add).not.toHaveBeenCalled();
  });
  it("reads a file into the same rows and names the lines it left out", async () => {
    open();
    const file = new File(["Date,Name\n01/05/2027,Spring day\nsoon,Later\n"], "holidays.csv", {
      type: "text/csv",
    });
    fireEvent.change(screen.getByLabelText(/^Holidays from a file/), { target: { files: [file] } });
    await waitFor(() =>
      expect((screen.getByLabelText(/^Name/) as HTMLInputElement).value).toBe("Spring day"),
    );
    expect(screen.getByRole("status").textContent).toContain("3");
  });
  it("takes at most 100 days at once, and says so", async () => {
    open();
    const days = Array.from({ length: 101 }, (_, n) =>
      new Date(Date.UTC(2027, 2, 11 + n)).toISOString().slice(0, 10),
    );
    const file = new File([days.map((d) => `${d},Day`).join("\n")], "holidays.csv");
    fireEvent.change(screen.getByLabelText(/^Holidays from a file/), { target: { files: [file] } });
    await waitFor(() => expect(screen.getAllByLabelText(/^Date/)).toHaveLength(100));
    expect(screen.getByRole("status").textContent).toContain("At most 100");
  });
  it("says how many appointments stand on the new days", async () => {
    add.mockResolvedValueOnce({ ok: true, data: { added: 1, booked: 2 } });
    open();
    fireEvent.change(screen.getByLabelText(/^Date/), { target: { value: "2027-05-01" } });
    fireEvent.change(screen.getByLabelText(/^Name/), { target: { value: "Spring day" } });
    fireEvent.click(screen.getByRole("button", { name: "Save holidays" }));
    expect((await screen.findByRole("status")).textContent).toContain(
      "2 appointments are booked on these days",
    );
  });
  it("removes one", async () => {
    open();
    fireEvent.click(screen.getByRole("button", { name: /Remove holiday Festival/ }));
    await waitFor(() =>
      expect(remove).toHaveBeenCalledWith({ holidayId: "b" }, expect.any(String)),
    );
  });
  it("is only for reading to anyone but the Owner", () => {
    open(false);
    expect(listed()).toHaveLength(3);
    expect(screen.queryByRole("button", { name: /Remove|Save|Copy/ })).toBeNull();
    expect(screen.queryByRole("textbox")).toBeNull();
  });
});
