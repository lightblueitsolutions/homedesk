import { act, fireEvent, render, screen, waitFor, within } from "@testing-library/react";
import type { ReactNode } from "react";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";

vi.mock("next/link", () => ({
  default: ({ href, children, ...rest }: { href: string; children: ReactNode }) => (
    <a href={href} {...rest}>
      {children}
    </a>
  ),
}));
const push = vi.fn();
vi.mock("next/navigation", () => ({ useRouter: () => ({ push, refresh: vi.fn() }) }));
const actions = vi.hoisted(() => ({
  askFile: vi.fn(),
  myFiles: vi.fn(),
  openFile: vi.fn(),
  saveOwnReport: vi.fn(),
  removeOwnReport: vi.fn(),
  previewOwnReport: vi.fn(),
  findPeople: vi.fn(),
}));
vi.mock("./server/actions", () => actions);

import { bindFormats, FALLBACK_REGIONAL } from "@/core/regional/bound";
import { CustomerPicker } from "./components/CustomerPicker";
import { DownloadButton } from "./components/DownloadButton";
import { FilesScreen } from "./components/FilesScreen";
import { choicesFor, moved, OwnReportForm } from "./components/OwnReportForm";
import { placeChoices } from "./model";
import { ReportListScreen } from "./components/ReportListScreen";
import { ReportScreen } from "./components/ReportScreen";
import { customerWords, type ReportOptions, type ReportPage } from "./model";

const words = customerWords("Client", "Clients");
const formats = bindFormats(FALLBACK_REGIONAL);
const id = (n: number) => `d1a00000-0000-4000-8000-00000000000${n}`;

const options = (over: Partial<ReportOptions> = {}): ReportOptions => ({
  key: "collections",
  kind: "table",
  group: "money",
  date_kind: "range",
  can_export: true,
  can_compare: true,
  views: ["collections", "collections_by_day"],
  branches: [
    { id: id(1), name: "Central", type_label: "Shop" },
    { id: id(2), name: "North", type_label: "Shop" },
  ],
  workspaces: [{ id: id(3), name: "Repairs" }],
  staff: null,
  stages: null,
  modes: null,
  ...over,
});
const page = (over: Partial<ReportPage> = {}): ReportPage => ({
  kind: "table",
  columns: [
    { key: "mode", type: "name" },
    { key: "net", type: "money" },
    { key: "tips", type: "money" },
  ],
  rows: [
    ["Cash", 1500, 20],
    ["Card", 500, 0],
  ],
  totals: { net: 9000, tips: 20 },
  count: 120,
  page: 1,
  size: 50,
  from: "2026-12-01",
  to: "2026-12-24",
  today: "2026-12-24",
  branch_id: null,
  type_label: "Shop",
  workspace_ids: null,
  stage_ids: null,
  mode_ids: null,
  staff_id: null,
  as_of: "2026-12-24T06:00:00Z",
  ...over,
});
const show = (over: Partial<Parameters<typeof ReportScreen>[0]> = {}) =>
  render(
    <ReportScreen
      reportKey="collections"
      options={options()}
      page={page()}
      asked={{}}
      words={words}
      formats={formats}
      {...over}
    />,
  );

beforeEach(() => {
  vi.clearAllMocks();
  actions.previewOwnReport.mockResolvedValue(page({ count: 1, rows: [["Cash", 1, 0]] }));
});
afterEach(() => vi.useRealTimers());

it("names the time zone its days and times are counted in", () => {
  show();
  expect(screen.getByText(/As of 24 Dec 2026, 11:30 AM \(Asia\/Kolkata\)/)).toBeTruthy();
});

describe("the list of reports", () => {
  const list = {
    can_export: true,
    reports: [
      { key: "jobs_late", group: "orders" },
      { key: "collections", group: "money" },
      { key: "points", group: "loyalty" },
    ],
  };
  const own = [
    { id: id(5), name: "Big bills", base: "invoice_rows", is_mine: false, made_by: "Asha" },
  ];
  it("shows only what the database lists, in groups, each with its line", () => {
    render(<ReportListScreen list={list} own={own} canMake words={words} />);
    expect(screen.getAllByRole("heading", { level: 2 }).map((h) => h.textContent)).toEqual([
      "My reports",
      "Orders",
      "Money",
      "Points and offers",
    ]);
    expect(screen.getByRole("link", { name: /^Collections/ }).getAttribute("href")).toBe(
      "/reports/collections",
    );
    // The older reports keep their own pages.
    expect(screen.getByRole("link", { name: /^Points issued/ }).getAttribute("href")).toBe(
      "/reports/points",
    );
    expect(screen.getByRole("link", { name: /Big bills/ }).textContent).toContain("Made by Asha");
    expect(screen.queryByText("Refunds and corrections")).toBeNull();
  });
  it("finds a report by any words of its name or its line", () => {
    render(<ReportListScreen list={list} own={own} canMake words={words} />);
    fireEvent.change(screen.getByRole("searchbox"), { target: { value: "MONEY mode" } });
    expect(screen.getAllByRole("heading", { level: 2 }).length).toBe(1);
    expect(screen.getByRole("link", { name: /^Collections/ })).toBeTruthy();
    // "late" is in the line of Collections too (Pay Later), but a report is named so: that one only.
    fireEvent.change(screen.getByRole("searchbox"), { target: { value: "late" } });
    expect(screen.getByRole("link", { name: /^Late orders/ })).toBeTruthy();
    expect(screen.queryByRole("link", { name: /^Collections/ })).toBeNull();
    fireEvent.change(screen.getByRole("searchbox"), { target: { value: "xyz" } });
    expect(screen.getByRole("status").textContent).toBe("No report has these words.");
  });
  it("offers files and own reports only to those who may have them", () => {
    render(
      <ReportListScreen
        list={{ ...list, can_export: false }}
        own={[]}
        canMake={false}
        words={words}
      />,
    );
    expect(screen.queryByRole("link", { name: "My files" })).toBeNull();
    expect(screen.queryByRole("link", { name: "Make a report" })).toBeNull();
  });
});

describe("one report", () => {
  it("shows the rows, the total of the whole report and how many rows there are", () => {
    const { container } = show();
    expect(screen.getByText("Rows 1 to 50 of 120", { exact: false })).toBeTruthy();
    const foot = container.querySelector("tfoot")!;
    expect(foot.textContent).toContain("Total");
    expect(foot.textContent).toContain("9,000");
    expect(screen.getByText(/Money received in these days/)).toBeTruthy();
    // Every cell names itself on a phone.
    container
      .querySelectorAll("tbody td")
      .forEach((c) => expect(c.getAttribute("data-label")).toBeTruthy());
  });
  it("keeps the filters on the way to the next rows and to the other view", () => {
    show({ asked: { period: "this_month", workspace_ids: [id(3)] } });
    const next = screen.getByRole("link", { name: "Next rows" }).getAttribute("href")!;
    expect(next).toContain("period=this_month");
    expect(next).toContain(`w=${id(3)}`);
    expect(next).toContain("page=2");
    expect(screen.queryByRole("link", { name: "Previous rows" })).toBeNull();
    const other = screen.getByRole("link", { name: "By day" }).getAttribute("href")!;
    expect(other).toMatch(/^\/reports\/collections_by_day\?/);
    expect(other).toContain("period=this_month");
  });
  it("keeps chosen days on the way through a list that has none, and says so when it is empty", () => {
    const { container } = show({
      reportKey: "balance_due",
      options: options({
        key: "balance_due",
        date_kind: "now",
        views: ["day_end", "balance_due"],
      }),
      page: page({ from: "2026-12-24", to: "2026-12-24", rows: [], totals: {}, count: 0 }),
      asked: { from: "2026-12-01", to: "2026-12-10" },
    });
    const back = screen.getAllByRole("link").map((l) => l.getAttribute("href")!);
    expect(back.find((h) => h.startsWith("/reports/day_end?"))).toContain(
      "from=2026-12-01&to=2026-12-10",
    );
    // Also when Show is pressed before the page is ready, as a plain form.
    const sent = new FormData(container.querySelector("form")!);
    expect([sent.get("from"), sent.get("to")]).toEqual(["2026-12-01", "2026-12-10"]);
    expect(screen.getByText("Nothing at this moment.")).toBeTruthy();
    expect(screen.queryByText("Nothing in this period.")).toBeNull();
  });
  it("sends the choices to the address", () => {
    show();
    fireEvent.change(screen.getByLabelText("Workspace"), { target: { value: id(3) } });
    fireEvent.change(screen.getByLabelText("Period"), { target: { value: "last_7" } });
    fireEvent.click(screen.getByRole("button", { name: "Show" }));
    expect(push).toHaveBeenCalledWith(
      `/reports/collections?period=last_7&b=type%3AShop&w=${id(3)}`,
      expect.anything(),
    );
  });
  it("offers days only for chosen days, and no filter the report does not know", () => {
    show();
    expect(screen.queryByLabelText("From")).toBeNull();
    expect(screen.queryByLabelText("Stage")).toBeNull();
    fireEvent.change(screen.getByLabelText("Period"), { target: { value: "" } });
    expect(screen.getByLabelText("From")).toBeTruthy();
  });
  it("has no download for a person who may not export", () => {
    show({ options: options({ can_export: false }) });
    expect(screen.queryByRole("button", { name: "Download" })).toBeNull();
  });
  it("says when the chosen days make no sense, and keeps the filters", () => {
    show({ page: null, asked: { from: "2026-12-24", to: "2026-12-01" } });
    expect(screen.getByRole("status").textContent).toContain("five years or less");
    expect(screen.getByLabelText("From")).toBeTruthy();
  });
  it("lays the busiest hours out with the days across", () => {
    const { container } = show({
      reportKey: "busiest_hours",
      options: options({ key: "busiest_hours", views: null }),
      page: page({
        columns: [
          { key: "weekday", type: "choice", choice: "weekday" },
          { key: "h0", type: "heat" },
          { key: "h1", type: "heat" },
          { key: "orders", type: "int" },
        ],
        rows: [
          ["1", 2, 1, 3],
          ["2", 0, 4, 4],
        ],
        totals: { h0: 2, h1: 5, orders: 7 },
        count: 2,
      }),
    });
    const rows = [...container.querySelectorAll("tr")].map((r) =>
      [...r.querySelectorAll("th, td")].map((c) => c.textContent),
    );
    expect(rows).toEqual([
      ["Hour", "Monday", "Tuesday", "Total"],
      ["00:00", "2", "0", "2"],
      ["01:00", "1", "4", "5"],
      ["Total", "3", "4", "7"],
    ]);
  });
});

describe("the location choices", () => {
  const two = [
    { id: id(1), name: "Central", type_label: "Shop" },
    { id: id(2), name: "Depot", type_label: "Warehouse" },
  ];
  it("puts a whole type together only for a person who may compare, and never two types", () => {
    expect(placeChoices({ branches: two, can_compare: true }).map((c) => c.label)).toEqual([
      "All Shop",
      "All Warehouse",
      "Central",
      "Depot",
    ]);
    expect(placeChoices({ branches: two, can_compare: false }).map((c) => c.label)).toEqual([
      "Central",
      "Depot",
    ]);
  });
});

describe("the download", () => {
  const go = vi.fn();
  beforeEach(() => {
    vi.useFakeTimers();
    vi.stubGlobal("location", { ...window.location, assign: go });
    go.mockClear();
  });
  afterEach(() => vi.unstubAllGlobals());
  const file = {
    id: "f1",
    key: "collections",
    format: "pdf",
    asked_at: "2026-12-24T06:00:00Z",
    error: null,
    rows: 120,
    expires_at: "2026-12-25T06:00:00Z",
    from: "2026-12-01",
    to: "2026-12-24",
    name: null,
  };
  const press = async (name: RegExp | string) =>
    act(async () => {
      fireEvent.click(screen.getByRole("button", { name }));
    });
  const wait = (ms: number) => act(async () => void (await vi.advanceTimersByTimeAsync(ms)));

  it("asks once, waits, and opens the file by itself with its number of rows", async () => {
    actions.askFile.mockResolvedValue({ ok: true, data: { id: "f1" } });
    actions.myFiles
      .mockResolvedValueOnce([{ ...file, status: "preparing" }])
      .mockResolvedValue([{ ...file, status: "ready" }]);
    actions.openFile.mockResolvedValue({ ok: true, data: { url: "https://files.example/x" } });
    show();
    await press("Download");
    await press(/PDF/);
    // The file is asked for with fixed days, so it holds what the screen shows.
    expect(actions.askFile.mock.calls[0]![0]).toEqual({
      key: "collections",
      format: "pdf",
      filters: { from: "2026-12-01", to: "2026-12-24", type_label: "Shop" },
      savedId: undefined,
    });
    expect(screen.getByText("Preparing your file…")).toBeTruthy();
    await wait(1_100);
    expect(go).not.toHaveBeenCalled();
    await wait(1_600);
    expect(go).toHaveBeenCalledExactlyOnceWith("https://files.example/x");
    expect(screen.getByText("Your file is ready: 120 rows.")).toBeTruthy();
    await wait(30_000);
    expect(actions.openFile).toHaveBeenCalledTimes(1);
  });
  it("lets the person go on when it takes long", async () => {
    actions.askFile.mockResolvedValue({ ok: true, data: { id: "f1" } });
    actions.myFiles.mockResolvedValue([{ ...file, status: "preparing" }]);
    render(<DownloadButton reportKey="collections" filters={{}} />);
    await press("Download");
    await press(/Excel/);
    await wait(25_000);
    expect(screen.getByText(/we will tell you when the file is ready/)).toBeTruthy();
    await press("Close");
    actions.myFiles.mockClear();
    await wait(60_000);
    expect(actions.myFiles).not.toHaveBeenCalled();
  });
  it("says why a file was refused or failed, and lets the person choose again", async () => {
    actions.askFile.mockResolvedValueOnce({ ok: false, error: "too_many" });
    render(<DownloadButton reportKey="collections" filters={{}} />);
    await press("Download");
    await press(/CSV/);
    expect(screen.getByRole("alert").textContent).toContain("Five files");
    actions.askFile.mockResolvedValueOnce({ ok: true, data: { id: "f1" } });
    actions.myFiles.mockResolvedValue([{ ...file, status: "failed", error: "too_large" }]);
    await press(/CSV/);
    await wait(1_100);
    expect(screen.getByRole("alert").textContent).toContain("too large");
    expect(go).not.toHaveBeenCalled();
  });
  it("lists the person's files, and opens only the ready ones", async () => {
    actions.openFile.mockResolvedValue({ ok: false, error: "link_ended" });
    actions.myFiles.mockResolvedValue([]);
    render(
      <FilesScreen
        words={words}
        files={[
          { ...file, format: "pdf", status: "ready" },
          { ...file, id: "f2", format: "csv", status: "failed", error: "signed_out", rows: null },
          {
            ...file,
            id: "f3",
            key: "own_report",
            name: "Big bills",
            from: "2000-01-01",
            format: "xlsx",
            status: "expired",
          },
        ]}
      />,
    );
    expect(screen.getAllByRole("button", { name: "Open" }).length).toBe(1);
    expect(screen.getByText(/signed out before/)).toBeTruthy();
    expect(screen.getByText("Big bills")).toBeTruthy();
    // All time is said in words, never as a day in the year 2000.
    expect(screen.getByText(/^All time up to /)).toBeTruthy();
    expect(screen.queryByText(/2000/)).toBeNull();
    await press("Open");
    expect(go).not.toHaveBeenCalled();
    expect(actions.myFiles).toHaveBeenCalled();
  });
});

describe("a report of one's own", () => {
  const all = [
    { key: "day", type: "date" },
    { key: "amount", type: "money" },
    { key: "note", type: "text" },
  ];
  it("puts the kept columns first and leaves out what the person may no longer choose", () => {
    expect(choicesFor(all, ["note", "secret", "day"])).toEqual([
      { key: "note", on: true },
      { key: "day", on: true },
      { key: "amount", on: false },
    ]);
    expect(choicesFor(all, undefined).every((c) => c.on)).toBe(true);
    expect(moved(["a", "b", "c"], 0, 1)).toEqual(["b", "a", "c"]);
    expect(moved(["a", "b"], 1, 1)).toEqual(["a", "b"]);
  });

  const form = (over = {}) =>
    render(
      <OwnReportForm
        own={{
          bases: [
            { base: "invoice_rows", columns: all },
            { base: "customers", columns: [{ key: "phone", type: "phone" }] },
          ],
          roles: [{ id: id(7), name: "Cashier" }],
        }}
        filterOptions={{ invoice_rows: options({ views: null }) }}
        words={words}
        {...over}
      />,
    );
  it("saves the columns in the order they stand, with the roles it is shared with", async () => {
    actions.saveOwnReport.mockResolvedValue({ ok: true, data: { id: id(8) } });
    const { container } = form();
    const banned = ["check", "box"].join("");
    expect(container.querySelector(`input[type="${banned}"], [role="${banned}"]`)).toBeNull();
    fireEvent.click(screen.getByRole("switch", { name: "Note" }));
    fireEvent.click(screen.getByRole("button", { name: "Move Amount up" }));
    fireEvent.click(screen.getByRole("switch", { name: "Cashier" }));
    fireEvent.click(screen.getByRole("button", { name: "Save report" }));
    expect((await screen.findByRole("alert")).textContent).toContain("2 to 80 letters");
    fireEvent.change(screen.getByLabelText("Name of the report"), { target: { value: "Bills" } });
    fireEvent.click(screen.getByRole("button", { name: "Save report" }));
    await waitFor(() => expect(push).toHaveBeenCalledWith(`/reports/own/${id(8)}`));
    expect(actions.saveOwnReport.mock.calls[0]![0]).toEqual({
      id: undefined,
      base: "invoice_rows",
      name: "Bills",
      columns: ["amount", "day"],
      filters: { period: "last_30" },
      shared_role_ids: [id(7)],
    });
  });
  it("shows the first rows after a pause, asked once", async () => {
    form();
    fireEvent.click(screen.getByRole("switch", { name: "Note" }));
    fireEvent.click(screen.getByRole("switch", { name: "Note" }));
    expect(await screen.findByRole("table")).toBeTruthy();
    expect(actions.previewOwnReport).toHaveBeenCalledTimes(1);
  });
  it("asks before it removes a report, and keeps it on a refusal", async () => {
    actions.removeOwnReport.mockResolvedValue({ ok: false, error: "not_found" });
    form({ report: { id: id(8), name: "Bills", base: "invoice_rows", is_mine: true } });
    fireEvent.click(screen.getByRole("button", { name: "Remove report" }));
    const dialog = screen.getByRole("dialog");
    expect(actions.removeOwnReport).not.toHaveBeenCalled();
    fireEvent.click(within(dialog).getByRole("button", { name: "Remove report" }));
    expect((await screen.findByRole("alert")).textContent).toContain("no longer there");
    expect(push).not.toHaveBeenCalled();
  });
});

describe("the report about one person", () => {
  it("finds people and links to their report, with the company's own word", async () => {
    actions.findPeople.mockResolvedValue([{ id: id(9), name: "Asha", phone: "•••• 1234" }]);
    render(<CustomerPicker words={words} />);
    fireEvent.change(screen.getByLabelText("Which client?"), { target: { value: "ash" } });
    fireEvent.click(screen.getByRole("button", { name: "Find" }));
    const link = await screen.findByRole("link", { name: /Asha/ });
    expect(link.getAttribute("href")).toBe(`/reports/customer_360?c=${id(9)}`);
    expect(link.textContent).toContain("•••• 1234");
  });
});
