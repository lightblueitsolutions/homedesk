import { describe, expect, it, vi } from "vitest";
import { Toaster, toast } from "@/core/ui/toast";
import { act, fireEvent, render, screen, waitFor, within } from "@testing-library/react";
import { TodayBoard } from "./components/TodayBoard";
import { DailySheetScreen } from "./components/DailySheetScreen";
import type { Counts, DailySheet, TodayBoard as Board } from "./model";

vi.mock("next/navigation", () => ({ useRouter: () => ({ push: vi.fn(), refresh: vi.fn() }) }));
// The map library needs a real browser; the board's map is checked in the browser gates.
vi.mock("./components/OutNowMap", () => ({
  OutNowMap: ({ pins }: { pins: unknown[] }) => (
    <div data-testid="map">{`${pins.length} pins`}</div>
  ),
}));

const { askFile } = vi.hoisted(() => ({ askFile: vi.fn() }));
vi.mock("@/modules/reports/server/actions", () => ({
  askFile,
  myFiles: vi.fn(async () => []),
  openFile: vi.fn(),
}));

const id = (n: number) => `00000000-0000-4000-8000-${String(n).padStart(12, "0")}`;
const counts = (over: Partial<Counts> = {}): Counts => ({
  new: 0,
  verification: 0,
  ready: 0,
  dispatched: 0,
  in_progress: 0,
  on_hold: 0,
  deferred: 0,
  pending_leads: 0,
  number_pending: 0,
  completed_today: 0,
  cancelled_today: 0,
  ...over,
});
const all = {
  stages: true,
  pending: true,
  out_now: true,
  sales: true,
  cash: true,
  verification: true,
  ratings: false,
};

const full: Board = {
  server_time: "2026-11-23T10:45:00Z",
  today: "2026-11-23",
  time_zone: "Asia/Kolkata",
  currency: "INR",
  branches: [
    { id: id(90), name: "Main clinic" },
    { id: id(91), name: "Collection centre" },
  ],
  can: all,
  stages: {
    branches: [
      { branch_id: id(90), branch_name: "Main clinic", counts: counts({ new: 2, in_progress: 1 }) },
      { branch_id: id(91), branch_name: "Collection centre", counts: counts({ deferred: 1 }) },
    ],
    totals: counts({ new: 2, in_progress: 1, deferred: 1, completed_today: 4 }),
  },
  pending: {
    count: 2,
    oldest_at: "2026-11-23T10:40:00Z",
    newest_at: "2026-11-23T10:43:00Z",
    workspaces: [
      {
        workspace_id: id(70),
        name: "Pharmacy delivery",
        count: 2,
        oldest_at: "2026-11-23T10:40:00Z",
      },
    ],
  },
  out_now: [
    {
      id: id(1),
      job_number: "PD-000001",
      branch_id: id(90),
      branch_name: "Main clinic",
      workspace_id: id(70),
      workspace_name: "Pharmacy delivery",
      stage_name: "Out for delivery",
      customer_name: "Anita",
      is_number_pending: false,
      person_name: "Ravi",
      entered_at: "2026-11-23T09:45:00Z",
      stage_changed_at: "2026-11-23T10:15:00Z",
      started_at: "2026-11-23T10:15:00Z",
      point: { latitude: 11.25, longitude: 75.78, recorded_at: "2026-11-23T10:44:30Z" },
    },
    {
      id: id(2),
      job_number: "PD-000002",
      branch_id: id(90),
      branch_name: "Main clinic",
      workspace_id: id(70),
      workspace_name: "Pharmacy delivery",
      stage_name: "Out for delivery",
      customer_name: null,
      is_number_pending: true,
      person_name: "Meera",
      entered_at: "2026-11-23T08:00:00Z",
      stage_changed_at: "2026-11-23T09:00:00Z",
      started_at: "2026-11-23T09:00:00Z",
      point: { latitude: 11.3, longitude: 75.8, recorded_at: "2026-11-23T10:00:00Z" },
    },
  ],
  sales: {
    total: 1450,
    jobs: 3,
    workspaces: [{ workspace_id: id(70), name: "Pharmacy delivery", total: 1450, jobs: 3 }],
  },
  cash: {
    total: 2200,
    overdue: 500,
    staff_count: 9,
    staff: [
      {
        staff_id: id(10),
        name: "Ravi",
        branch_name: "Main clinic",
        cash_in_hand: 1700,
        overdue: 500,
      },
    ],
    drivers_pending: 300,
  },
  verification: {
    count: 1,
    workspaces: [{ workspace_id: id(70), name: "Pharmacy delivery", count: 1 }],
  },
  ratings: { count: 4, average: 4.3, low: 1 },
};

const none = {
  ...full,
  branches: [],
  can: {
    ...all,
    stages: false,
    pending: false,
    out_now: false,
    sales: false,
    cash: false,
    verification: false,
  },
  stages: null,
  pending: null,
  out_now: null,
  sales: null,
  cash: null,
  verification: null,
  ratings: null,
};

const show = (b: Board, refresh = vi.fn(async () => b)) =>
  render(<TodayBoard initialBoard={b} branchId={null} refresh={refresh} />);

describe("Today board", () => {
  it("puts the pending leads first, with a large live timer of the oldest wait", () => {
    const { container } = show(full);
    const pending = screen.getByRole("heading", { name: /Pending leads/ }).closest("section")!;
    expect(container.querySelector(".today-pending")).toBe(pending);
    // It comes before every other tile on the page.
    const tiles = [...container.querySelectorAll("section, .hd-card, [class*='card']")];
    expect(tiles.indexOf(pending)).toBe(0);
    expect(within(pending).getByText("2")).toBeTruthy();
    expect(pending.querySelector(".jobs-timer--big")?.textContent).toMatch(/5m 00s/);
    expect(
      within(pending)
        .getByRole("link", { name: /Confirm now/ })
        .getAttribute("href"),
    ).toBe(`/jobs?w=${id(70)}`);
  });

  it("shows the day by stage as one strip, the day's totals and one short row per branch", () => {
    show(full);
    const panel = screen.getByRole("heading", { name: "Jobs today by stage" }).closest("section")!;
    const strip = within(panel).getByRole("list", { name: "Open jobs in each stage" });
    const stages = within(strip).getAllByRole("listitem");
    expect(stages.map((li) => li.textContent)).toEqual([
      "New2",
      "Verification0",
      "Ready0",
      "Dispatched0",
      "In progress1",
      "On hold0",
      "Deferred1",
    ]);
    // A stage with nothing in it keeps its place but is quiet.
    expect(stages[1]!.getAttribute("data-zero")).toBe("true");
    expect(stages[0]!.getAttribute("data-zero")).toBeNull();
    expect(within(panel).getByText("4 open")).toBeTruthy();
    expect(panel.querySelector(".today-flow__done")!.textContent).toBe("4 completed0 cancelled");
    // What needs a look is flagged apart from the strip.
    expect(within(panel).getByText("Deferred · 1")).toBeTruthy();
    // One row per branch, each opening that branch's Today; no ten tiles per branch any more.
    const main = within(panel).getByText("Main clinic").closest("a")!;
    expect(within(main).getByText("Show only")).toBeTruthy();
    expect(main.getAttribute("href")).toBe(`/?b=${id(90)}`);
    expect(within(main).getByText("New 2 · In progress 1")).toBeTruthy();
    expect(within(panel).getByText("Collection centre").closest("a")!.textContent).toContain(
      "Deferred 1",
    );
    expect(screen.queryByText("Completed today")).toBeNull();
  });

  it("shows no per-branch rows once one branch is chosen", () => {
    render(<TodayBoard initialBoard={full} branchId={id(90)} refresh={vi.fn(async () => null)} />);
    expect(screen.queryByText("Show only")).toBeNull();
    expect(screen.getByRole("list", { name: "Open jobs in each stage" })).toBeTruthy();
  });

  it("keeps every location in the choice while the board shows one of them", async () => {
    // The database names only the asked location in a board of one location.
    const one = { ...full, branches: full.branches.slice(0, 1) };
    const both = full.branches.map((b) => b.name);
    const choice = () => screen.getByRole("combobox") as HTMLSelectElement;
    const names = () => [...choice().options].map((o) => o.text).slice(1);

    const picked = render(
      <TodayBoard
        initialBoard={one}
        branchId={id(90)}
        locations={full.branches}
        refresh={vi.fn(async () => one)}
      />,
    );
    expect(names()).toEqual(both);
    picked.unmount();

    // A closed location opened from an old link is not in the list of open ones, but is still named.
    const old = render(
      <TodayBoard
        initialBoard={one}
        branchId={id(90)}
        locations={full.branches.slice(1)}
        refresh={vi.fn(async () => one)}
      />,
    );
    expect(choice().selectedOptions[0]!.text).toBe(both[0]);
    expect(choice().options[0]!.value).toBe("");
    old.unmount();

    const refresh = vi.fn(async () => one);
    show(full, refresh);
    fireEvent.change(choice(), { target: { value: id(90) } });
    await waitFor(() => expect(refresh).toHaveBeenCalledWith({ branchId: id(90) }));
    expect(names()).toEqual(both);
    fireEvent.change(choice(), { target: { value: "" } });
    expect(window.location.search).toBe("?b=all");
  });

  it("goes back to the location of the figures when another could not be read (DL-6232)", async () => {
    window.history.replaceState(null, "", "/?b=all");
    const refresh = vi.fn(async (): Promise<Board | null> => null);
    render(
      <>
        <Toaster />
        <TodayBoard initialBoard={full} branchId={null} refresh={refresh} />
      </>,
    );
    const choice = screen.getByRole<HTMLSelectElement>("combobox");
    await act(async () => fireEvent.change(choice, { target: { value: id(91) } }));
    expect(refresh).toHaveBeenCalledWith({ branchId: id(91) });
    expect(choice.value).toBe("");
    expect(window.location.search).toBe("?b=all");
    expect(screen.getByText(/could not be opened just now/)).toBeTruthy();
    // The next try works as usual, and then a failed refresh leaves the choice alone.
    refresh.mockResolvedValueOnce({ ...full, branches: [full.branches[1]!] });
    await act(async () => fireEvent.change(choice, { target: { value: id(91) } }));
    expect(choice.value).toBe(id(91));
    await act(async () => fireEvent.click(screen.getByRole("button", { name: "Reload board" })));
    expect(choice.value).toBe(id(91));
    expect(screen.getByText(/could not be read just now/)).toBeTruthy();
    act(() => toast.clear());
  });

  it("follows Back and Forward with the figures (DL-6232)", async () => {
    window.history.replaceState(null, "", "/");
    const refresh = vi.fn(async () => full);
    show(full, refresh);
    const choice = screen.getByRole<HTMLSelectElement>("combobox");
    await act(async () => fireEvent.change(choice, { target: { value: id(91) } }));
    expect(window.location.search).toBe(`?b=${id(91)}`);
    await act(async () => {
      window.history.replaceState(null, "", "/");
      window.dispatchEvent(new PopStateEvent("popstate"));
    });
    expect(refresh).toHaveBeenLastCalledWith({ branchId: null });
    expect(choice.value).toBe("");
  });

  it("lists who is out now with both live timers and a last-seen note for an old point", () => {
    show(full);
    const first = screen.getByRole("link", { name: /^PD-000001/ }).closest("li")!;
    expect(within(first).getByTitle("Since entry")).toBeTruthy();
    expect(within(first).getByTitle("In stage")).toBeTruthy();
    expect(within(first).getByText("Live")).toBeTruthy();
    const second = screen.getByRole("link", { name: /^PD-000002/ }).closest("li")!;
    expect(within(second).getByText(/Last seen/)).toBeTruthy();
    expect(within(second).getByText("Number pending")).toBeTruthy();
    expect(screen.getByTestId("map").textContent).toBe("2 pins");
  });

  it("shows sales, cash in hand with overdue, and what waits for verification", () => {
    show(full);
    expect(screen.getAllByText(/1,450\.00/).length).toBeGreaterThan(0);
    expect(screen.getByText(/2,200\.00/)).toBeTruthy();
    expect(screen.getAllByText(/500\.00/).length).toBeGreaterThan(0);
    expect(screen.getByText("And 8 more")).toBeTruthy();
    expect(screen.getByRole("link", { name: "Cash overview" }).getAttribute("href")).toBe(
      "/money/cash",
    );
    expect(screen.getByRole("heading", { name: /Pending verification/ })).toBeTruthy();
  });

  it("shows no tile and no figure to someone the database gave none", () => {
    show(none);
    expect(screen.getByText(/Nothing to show here for your role/)).toBeTruthy();
    expect(screen.queryByText(/Pending leads/)).toBeNull();
    expect(screen.queryByText(/Recorded sales today/)).toBeNull();
    expect(screen.queryByText(/Cash in hand/)).toBeNull();
    expect(screen.queryByRole("link", { name: /Daily job sheet/ })).toBeNull();
  });

  it("shows only the tiles the database sent (a receptionist: no sales, cash or out now)", () => {
    show({
      ...full,
      can: { ...full.can, out_now: false, sales: false, cash: false, verification: false },
      out_now: null,
      sales: null,
      cash: null,
      verification: null,
    });
    expect(screen.getByText(/Pending leads/)).toBeTruthy();
    expect(screen.queryByText(/Recorded sales today/)).toBeNull();
    expect(screen.queryByText(/Out now/)).toBeNull();
    expect(screen.queryByText(/Cash in hand/)).toBeNull();
  });

  it("shows today's ratings to people allowed to see them", () => {
    show(full);
    expect(screen.getByText("Ratings today")).toBeTruthy();
    expect(screen.getByText("4.3")).toBeTruthy();
    expect(screen.getByText("4 ratings")).toBeTruthy();
    expect(screen.getByText("1 with 1 or 2 stars")).toBeTruthy();
    expect(screen.getByRole("link", { name: "All ratings" }).getAttribute("href")).toBe("/ratings");
  });

  it("gives the Out now region its title as its name", () => {
    show(full);
    expect(screen.getByRole("region", { name: "Out now" })).toBeTruthy();
  });

  it("warns about a new lead even when another was confirmed in the same refresh", async () => {
    toast.clear();
    render(<Toaster />);
    const next = {
      ...full,
      pending: { ...full.pending!, count: 2, newest_at: "2026-11-23T10:44:50Z" },
    };
    show(
      full,
      vi.fn(async () => next),
    );
    await act(async () => {
      fireEvent.click(screen.getByRole("button", { name: "Reload board" }));
    });
    // The new-lead message floats over the page (standard 8.1 section 25.2).
    expect(document.querySelector(".hd-toast")?.textContent).toMatch(/1/);
  });

  it("refreshes on the button and warns when a new lead arrives", async () => {
    toast.clear();
    render(<Toaster />);
    const next = {
      ...full,
      pending: { ...full.pending!, count: 3, newest_at: "2026-11-23T10:44:50Z" },
    };
    const refresh = vi.fn(async () => next);
    show(full, refresh);
    await act(async () => {
      fireEvent.click(screen.getByRole("button", { name: "Reload board" }));
    });
    expect(refresh).toHaveBeenCalledWith({ branchId: null });
    // The new-lead message floats over the page (standard 8.1 section 25.2).
    expect(document.querySelector(".hd-toast")?.textContent).toMatch(/1/);
  });
});

const sheet: DailySheet = {
  branch: { id: id(90), name: "Main clinic", trade_name: "Demo Clinic" },
  day: "2026-11-23",
  today: "2026-11-23",
  time_zone: "Asia/Kolkata",
  generated_at: "2026-11-23T10:45:00Z",
  jobs: [
    {
      id: id(7),
      job_number: "PD-000007",
      customer_name: "Anita",
      is_number_pending: false,
      address: "12 MG Road, near the park, 673001",
      workspace_name: "Pharmacy delivery",
      staff: "Ravi, Meera",
      stage_name: "New",
      stage_tag: "new",
      requested_on: "2026-11-15",
      requested_window: "Evening",
      is_deferred: true,
      due_on: "2026-11-22",
      is_carried_over: true,
    },
    {
      id: id(8),
      job_number: "LS-000008",
      customer_name: null,
      is_number_pending: true,
      address: null,
      workspace_name: "Lab sample collection",
      staff: null,
      stage_name: "Ready",
      stage_tag: "ready",
      requested_on: "2026-11-23",
      requested_window: null,
      is_deferred: false,
      due_on: "2026-11-23",
      is_carried_over: false,
    },
  ],
  truncated: false,
};

describe("Daily job sheet", () => {
  it("says when the day had more jobs than the sheet shows", () => {
    render(
      <DailySheetScreen
        sheet={{ ...sheet, truncated: true }}
        branches={[sheet.branch]}
        customerLabel="Patient"
      />,
    );
    expect(screen.getByText(/more than 2,000 jobs/)).toBeTruthy();
  });

  it("lists job number, customer, address, workspace, staff and stage for every job", () => {
    render(<DailySheetScreen sheet={sheet} branches={[sheet.branch]} customerLabel="Patient" />);
    expect(screen.getByRole("columnheader", { name: "Patient" })).toBeTruthy();
    const row = screen.getByRole("link", { name: "PD-000007" }).closest("tr")!;
    for (const text of [
      "Anita",
      "12 MG Road, near the park, 673001",
      "Pharmacy delivery",
      "Ravi, Meera",
      "New",
    ])
      expect(within(row).getByText(text)).toBeTruthy();
    // A deferred job is carried over from its call-back day, not the day first asked for.
    expect(within(row).getByText(/From 22 Nov 2026/)).toBeTruthy();
    const other = screen.getByRole("link", { name: "LS-000008" }).closest("tr")!;
    expect(within(other).getByText("Number pending")).toBeTruthy();
    expect(within(other).getByText("At the branch")).toBeTruthy();
    expect(within(other).getByText("Not assigned")).toBeTruthy();
  });

  it("prints a clean page, named after the branch and day", () => {
    let titleWhilePrinting = "";
    const print = vi.spyOn(window, "print").mockImplementation(() => {
      titleWhilePrinting = document.title;
    });
    render(<DailySheetScreen sheet={sheet} branches={[sheet.branch]} customerLabel="Patient" />);
    fireEvent.click(screen.getByRole("button", { name: "Print" }));
    expect(print).toHaveBeenCalledOnce();
    expect(titleWhilePrinting).toBe("job-sheet-Main-clinic-2026-11-23");
    window.dispatchEvent(new Event("afterprint"));
    expect(document.title).not.toBe("job-sheet-Main-clinic-2026-11-23");
  });

  it("downloads the list of that day and place as a real file, for people who may download (P1B-160)", async () => {
    askFile.mockResolvedValue({ ok: true, data: { id: id(500) } });
    const { rerender } = render(
      <DailySheetScreen sheet={sheet} branches={[sheet.branch]} customerLabel="Patient" />,
    );
    expect(screen.queryByRole("button", { name: "Download" })).toBeNull();
    rerender(
      <DailySheetScreen
        sheet={sheet}
        branches={[sheet.branch]}
        customerLabel="Patient"
        canDownload
      />,
    );
    fireEvent.click(screen.getByRole("button", { name: "Download" }));
    fireEvent.click(screen.getByRole("button", { name: /^PDF/ }));
    await waitFor(() => expect(askFile).toHaveBeenCalledOnce());
    expect(askFile.mock.calls[0]![0]).toMatchObject({
      key: "job_sheet",
      format: "pdf",
      filters: { day: "2026-11-23", branch_id: id(90) },
    });
  });

  it("moves a day back and forth", () => {
    render(<DailySheetScreen sheet={sheet} branches={[sheet.branch]} customerLabel="Patient" />);
    expect(screen.getByRole("link", { name: "Previous day" }).getAttribute("href")).toBe(
      `/today/sheet?b=${id(90)}&d=2026-11-22`,
    );
    expect(screen.getByRole("link", { name: "Next day" }).getAttribute("href")).toBe(
      `/today/sheet?b=${id(90)}&d=2026-11-24`,
    );
  });

  it("says so when the day has no jobs", () => {
    render(
      <DailySheetScreen
        sheet={{ ...sheet, jobs: [] }}
        branches={[sheet.branch]}
        customerLabel="Patient"
      />,
    );
    expect(screen.getByText("No jobs for this branch on this day.")).toBeTruthy();
  });
});
