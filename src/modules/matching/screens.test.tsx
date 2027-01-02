import { beforeEach, describe, expect, it, vi } from "vitest";
import { act, fireEvent, render, screen, waitFor, within } from "@testing-library/react";
import type { ReactNode } from "react";
import { fileOf } from "@/core/files/test-zip";
import { bindFormats, FALLBACK_REGIONAL } from "@/core/regional/bound";

const push = vi.fn();
vi.mock("next/link", () => ({
  default: ({ href, children, ...rest }: { href: string; children: ReactNode }) => (
    <a href={href} {...Object.fromEntries(Object.entries(rest).filter(([k]) => k !== "scroll"))}>
      {children}
    </a>
  ),
}));
vi.mock("next/navigation", () => ({ useRouter: () => ({ push, refresh: vi.fn() }) }));

import { HistoryList } from "./components/HistoryList";
import { MatchScreen } from "./components/MatchScreen";
import { ResultScreen } from "./components/ResultScreen";
import { unpackLines } from "./lib/lines";
import type { MatchInput, Place, ResultRow, Upload } from "./model";

const formats = bindFormats(FALLBACK_REGIONAL);
const banned = ["check", "box"].join("");
const noCheckbox = (c: HTMLElement) =>
  expect(c.querySelector(`input[type="${banned}"], [role="${banned}"]`)).toBeNull();

const places: Place[] = [
  { id: "p1", name: "North", is_active: true, own_format: false, columns: null },
  {
    id: "p2",
    name: "South",
    is_active: true,
    own_format: false,
    columns: { number: "Doc", amount: "Sum" },
  },
];

const choose = async (name: string, content: string) => {
  const f = fileOf(name, content);
  const file = new File([content], name);
  Object.defineProperty(file, "arrayBuffer", { value: f.arrayBuffer });
  await act(async () => {
    fireEvent.change(screen.getByLabelText("Bill list from the billing software"), {
      target: { files: [file] },
    });
  });
};

const CSV =
  'Sales register\nBill No,Party,Net Amount,Bill Date\nS-1,A,"1,180.00",02/04/2026\nS-2,B,abc,09/04/2026\nS-3,C,20,09/04/2026\n';

describe("choosing a file", () => {
  const submit = vi.fn();
  beforeEach(() => {
    push.mockClear();
    submit.mockReset();
    submit.mockResolvedValue({ ok: true, data: { id: "r1" } });
  });
  const open = () => render(<MatchScreen places={places} today="2026-05-02" submit={submit} />);

  it("reads it here, fills in the columns and dates, and sends only the lines", async () => {
    const { container } = open();
    await choose("april.csv", CSV);
    expect(await screen.findByText("Check the columns")).toBeTruthy();
    expect(
      (screen.getByLabelText(/^Bill number/) as HTMLSelectElement).selectedOptions[0]!.text,
    ).toBe("Bill No");
    expect(
      (screen.getByLabelText(/^Bill amount/) as HTMLSelectElement).selectedOptions[0]!.text,
    ).toBe("Net Amount");
    expect((screen.getByLabelText(/^First bill date/) as HTMLInputElement).value).toBe(
      "2026-04-02",
    );
    expect((screen.getByLabelText(/^Last bill date/) as HTMLInputElement).value).toBe("2026-04-09");
    // The person can see at once that a wrong column was chosen.
    expect(screen.getByText("Cannot read: abc")).toBeTruthy();
    expect(screen.getByText("3 lines · total ₹1,200.00")).toBeTruthy();
    expect(screen.getByText(/1 line has an amount or a date that cannot be read/)).toBeTruthy();
    noCheckbox(container);

    await act(async () => {
      fireEvent.click(screen.getByRole("button", { name: "Match" }));
    });
    await waitFor(() => expect(push).toHaveBeenCalledWith("/money/matching/r1"));
    const raw = submit.mock.calls[0]![0] as MatchInput;
    const sent = { ...raw, lines: unpackLines(raw.lines) };
    expect(sent).toEqual({
      branchId: "p1",
      from: "2026-04-02",
      to: "2026-04-09",
      fileName: "april.csv",
      columns: { number: "Bill No", amount: "Net Amount", date: "Bill Date" },
      lines: [
        [3, "S-1", "1180.00", "2026-04-02"],
        [4, "S-2", "", "2026-04-09"],
        [5, "S-3", "20.00", "2026-04-09"],
      ],
    });
    expect(JSON.stringify(sent)).not.toContain("Party");
  });

  it("uses the columns of last time at that location", async () => {
    open();
    fireEvent.change(screen.getByLabelText(/^Branch/), { target: { value: "p2" } });
    await choose("a.csv", "Doc;Name;Sum;Total\n1;x;5,00;6,00\n2;y;7,50;8,00\n");
    expect(await screen.findByText("Filled in from last time.")).toBeTruthy();
    expect(
      (screen.getByLabelText(/^Bill amount/) as HTMLSelectElement).selectedOptions[0]!.text,
    ).toBe("Sum");
    expect(screen.getByText("2 lines · total ₹12.50")).toBeTruthy();
    expect(screen.getByText(/Without a date column/)).toBeTruthy();
  });

  it("does not send before both columns are chosen, or with one column chosen twice", async () => {
    open();
    await choose("a.csv", "Alpha,Beta\nx,1\n");
    expect((await screen.findByRole("button", { name: "Match" })).hasAttribute("disabled")).toBe(
      true,
    );
    expect(
      screen.getByText("Choose the columns with the bill number and the amount."),
    ).toBeTruthy();
    fireEvent.change(screen.getByLabelText(/^Bill number/), { target: { value: "0" } });
    fireEvent.change(screen.getByLabelText(/^Bill amount/), { target: { value: "0" } });
    expect(screen.getByText("Choose a different column for each.")).toBeTruthy();
    fireEvent.change(screen.getByLabelText(/^Bill amount/), { target: { value: "1" } });
    expect(screen.getByRole("button", { name: "Match" }).hasAttribute("disabled")).toBe(false);
  });

  it("says why a file cannot be read, and lets the person choose another", async () => {
    open();
    await choose("a.xls", "<html><table></table></html>");
    expect((await screen.findByRole("alert")).textContent).toMatch(/web page with an Excel name/);
    await choose("a.csv", "Bill No,Net\nS1,5\n");
    expect(await screen.findByText("Check the columns")).toBeTruthy();
    expect(screen.queryByRole("alert")).toBeNull();
  });

  it("lets the person choose the same file again after repairing it, and moves the reader along", async () => {
    open();
    const input = screen.getByLabelText("Bill list from the billing software") as HTMLInputElement;
    await choose("a.xls", "<html></html>");
    expect(input.value).toBe("");
    await choose("a.csv", "Bill No,Net\nS1,5\n");
    expect(document.activeElement?.textContent).toContain("Check the columns");
  });

  it("says when the file writes dates or amounts another way than the company", async () => {
    open();
    await choose("a.csv", "Bill No;Net;Bill Date\nS1;1.180,50;01/25/2026\nS2;7,50;01/26/2026\n");
    expect(
      await screen.findByText(/reads the dates in this file with the month first/),
    ).toBeTruthy();
    expect(screen.getByText(/reads the comma in these amounts as the decimal sign/)).toBeTruthy();
  });

  it("shows what the server refused and keeps everything that was chosen", async () => {
    submit.mockResolvedValue({ ok: false, error: "dates_invalid" });
    open();
    await choose("april.csv", CSV);
    fireEvent.change(await screen.findByLabelText(/^First bill date/), {
      target: { value: "2026-04-05" },
    });
    expect(screen.getByText("1 line is outside these dates and will be left out.")).toBeTruthy();
    await act(async () => {
      fireEvent.click(screen.getByRole("button", { name: "Match" }));
    });
    expect((await screen.findByRole("alert")).textContent).toMatch(/first and the last bill date/);
    expect((screen.getByLabelText(/^First bill date/) as HTMLInputElement).value).toBe(
      "2026-04-05",
    );
    expect(push).not.toHaveBeenCalled();
  });

  it("keeps everything when the connection breaks, and can be sent again", async () => {
    submit.mockRejectedValueOnce(new Error("offline"));
    open();
    await choose("april.csv", CSV);
    fireEvent.change(await screen.findByLabelText(/^Last bill date/), {
      target: { value: "2026-04-30" },
    });
    const match = () => screen.getByRole("button", { name: "Match" });
    await act(async () => {
      fireEvent.click(match());
    });
    expect(screen.getByRole("alert").textContent).toMatch(
      /No answer came back.*Nothing is saved twice/,
    );
    expect(push).not.toHaveBeenCalled();
    await act(async () => {
      fireEvent.click(match());
    });
    expect((submit.mock.calls.at(-1)![0] as MatchInput).to).toBe("2026-04-30");
    expect(push).toHaveBeenCalledWith("/money/matching/r1");
  });

  it("does not send without both dates", async () => {
    open();
    await choose("april.csv", CSV);
    fireEvent.change(await screen.findByLabelText(/^Last bill date/), { target: { value: "" } });
    expect(screen.getByRole("button", { name: "Match" }).hasAttribute("disabled")).toBe(true);
  });

  it("reads the columns again from the line that is chosen for their names", async () => {
    open();
    await choose("april.csv", CSV);
    const first = (label: RegExp) =>
      (screen.getByLabelText(label) as HTMLSelectElement).selectedOptions[0]!.text;
    fireEvent.change(await screen.findByLabelText("Line with the column names"), {
      target: { value: "-1" },
    });
    // Without names nothing is guessed, and nothing can be sent on a guess.
    expect(first(/^Bill amount/)).toBe("Choose a column");
    expect(screen.getByRole("button", { name: "Match" }).hasAttribute("disabled")).toBe(true);
    fireEvent.change(screen.getByLabelText("Line with the column names"), {
      target: { value: "1" },
    });
    expect(first(/^Bill amount/)).toBe("Net Amount");
    // Without the date column every line counts, and none is sent with a date.
    fireEvent.change(screen.getByLabelText(/^Bill date/), { target: { value: "-1" } });
    expect(screen.getByText(/Without a date column/)).toBeTruthy();
    fireEvent.change(screen.getByLabelText(/^First bill date/), {
      target: { value: "2026-04-01" },
    });
    fireEvent.change(screen.getByLabelText(/^Last bill date/), {
      target: { value: "2026-04-30" },
    });
    await act(async () => {
      fireEvent.click(screen.getByRole("button", { name: "Match" }));
    });
    const sent = submit.mock.calls[0]![0] as MatchInput;
    expect(sent.columns).toEqual({ number: "Bill No", amount: "Net Amount" });
    expect(unpackLines(sent.lines)!.map((l) => l[3])).toEqual([null, null, null]);
  });

  it("refuses a file that is too large before opening it", async () => {
    open();
    const file = new File(["x"], "year.csv");
    const opened = vi.fn();
    Object.defineProperty(file, "size", { value: 200 * 1024 * 1024 });
    Object.defineProperty(file, "arrayBuffer", { value: opened });
    await act(async () => {
      fireEvent.change(screen.getByLabelText("Bill list from the billing software"), {
        target: { files: [file] },
      });
    });
    expect(screen.getByRole("alert").textContent).toMatch(/larger than .* Export a shorter period/);
    expect(opened).not.toHaveBeenCalled();
  });

  it("goes back to choosing a file, and nothing of the first one stays", async () => {
    open();
    await choose("april.csv", CSV);
    fireEvent.click(await screen.findByRole("button", { name: "Choose another file" }));
    expect(screen.queryByText("Check the columns")).toBeNull();
    await choose("may.csv", "Bill No,Net,Bill Date\nM-1,5,01/05/2026\n");
    await act(async () => {
      fireEvent.click(await screen.findByRole("button", { name: "Match" }));
    });
    const sent = submit.mock.calls[0]![0] as MatchInput;
    expect(sent.fileName).toBe("may.csv");
    expect([sent.from, sent.to]).toEqual(["2026-05-01", "2026-05-01"]);
  });
});

const upload: Upload = {
  id: "r1",
  branch_id: "p1",
  branch_name: "North",
  file_name: "april.csv",
  compared_from: "2026-04-01",
  compared_to: "2026-04-30",
  row_count: 9,
  matched_count: 95,
  amount_differs_count: 1,
  billing_only_count: 2,
  homedesk_only_count: 1,
  duplicate_count: 1,
  unreadable_count: 1,
  outside_count: 3,
  withdrawn_count: 1,
  matched_total: "9500.00",
  differs_billing_total: "110.00",
  differs_homedesk_total: "100.00",
  billing_only_total: "50.00",
  homedesk_only_total: "70.00",
  duplicate_total: "20.00",
  created_at: "2026-05-02T04:30:00Z",
  made_by: "Person One",
};
const row = (over: Partial<ResultRow>): ResultRow => ({
  id: Math.random().toString(),
  result: "amount_differs",
  invoice_number: "S-1",
  homedesk_number: "S-1",
  file_row_number: 4,
  file_lines: [4],
  billing_amount: "110.00",
  billing_on: "2026-04-02",
  homedesk_amount: "100.00",
  orders: [{ id: "o1", number: "PD-1", amount: "100.00", cancelled: false }],
  problem: null,
  hint: null,
  hint_value: null,
  ...over,
});

describe("earlier results", () => {
  const list = (over: Partial<Upload>) =>
    render(
      <HistoryList
        history={{ total: 1, items: [{ ...upload, ...over }] }}
        page={1}
        formats={formats}
      />,
    );
  const none = {
    amount_differs_count: 0,
    billing_only_count: 0,
    homedesk_only_count: 0,
    duplicate_count: 0,
    unreadable_count: 0,
  };
  it("say what is open, that all is well, or that there was nothing to compare", () => {
    list({}).unmount();
    list(none);
    expect(screen.getByText("Everything matches")).toBeTruthy();
    list({ ...none, matched_count: 0 });
    expect(screen.getByText("Nothing was compared")).toBeTruthy();
  });
});

describe("a result", () => {
  it("counts and totals every kind, and each count is a link to its lines", () => {
    const { container } = render(
      <ResultScreen
        upload={upload}
        kind="amount_differs"
        rows={[
          row({
            invoice_number: "s 1",
            orders: [
              { id: "o1", number: "PD-1", amount: "60.00", cancelled: false },
              { id: "o2", number: "PD-2", amount: "40.00", cancelled: true },
            ],
          }),
        ]}
        page={1}
        formats={formats}
      />,
    );
    const tabs = within(screen.getByRole("navigation", { name: "Results" }));
    expect(tabs.getByRole("link", { name: /Only in billing.*2.*₹50/ }).getAttribute("href")).toBe(
      "/money/matching/r1?show=billing_only",
    );
    expect(tabs.getByRole("link", { name: /Amount differs/ }).getAttribute("aria-current")).toBe(
      "page",
    );
    expect(tabs.getByRole("link", { name: /Amount differs/ }).textContent).toMatch(
      /Billing ₹110.00.*HomeDesk ₹100.00/,
    );
    // Shown as it was typed, with the other spelling and both orders.
    expect(screen.getByText("s 1")).toBeTruthy();
    expect(screen.getByText("Written S-1 in HomeDesk")).toBeTruthy();
    expect(screen.getByText("Sum of 2 orders")).toBeTruthy();
    expect(screen.getByRole("link", { name: "PD-1" }).getAttribute("href")).toBe("/jobs/o1");
    expect(screen.getByText("cancelled")).toBeTruthy();
    expect(screen.getByText("₹10.00")).toBeTruthy();
    expect(screen.getByText("3 lines of the file outside these dates were left out.")).toBeTruthy();
    expect(
      screen.getByText("1 bill corrected to zero in HomeDesk and not in the file was left out."),
    ).toBeTruthy();
    noCheckbox(container);
  });

  it("offers the file only to who may have it", async () => {
    const show = (mayDownload: boolean) =>
      render(
        <ResultScreen
          upload={upload}
          kind="matched"
          rows={[]}
          page={1}
          formats={formats}
          mayDownload={mayDownload}
        />,
      );
    const without = show(false);
    expect(screen.queryByRole("button", { name: /Excel/ })).toBeNull();
    without.unmount();

    const { container } = show(true);
    const asked = vi.fn(async () => new Response("{}", { status: 403 }));
    vi.stubGlobal("fetch", asked);
    fireEvent.click(screen.getByRole("button", { name: "Excel" }));
    expect((await screen.findByRole("alert")).textContent).toBe(
      "You may not download this result.",
    );
    expect(asked).toHaveBeenCalledWith(
      "/api/matching/r1/file",
      expect.objectContaining({ method: "POST", body: JSON.stringify({ format: "xlsx" }) }),
    );

    // A file that comes is saved under a name that says what it is.
    const saved: string[] = [];
    vi.stubGlobal("fetch", async () => new Response("file"));
    URL.createObjectURL = () => "blob:made";
    URL.revokeObjectURL = () => {};
    const click = vi.spyOn(HTMLAnchorElement.prototype, "click").mockImplementation(function (
      this: HTMLAnchorElement,
    ) {
      saved.push(this.download);
    });
    fireEvent.click(screen.getByRole("button", { name: "PDF" }));
    await waitFor(() => expect(saved).toEqual(["bill-matching-2026-04-01-to-2026-04-30.pdf"]));
    expect(screen.queryByRole("alert")).toBeNull();
    click.mockRestore();
    vi.unstubAllGlobals();
    noCheckbox(container);
  });

  it("says where HomeDesk has something close", () => {
    render(
      <ResultScreen
        upload={upload}
        kind="billing_only"
        page={1}
        formats={formats}
        rows={[
          row({
            result: "billing_only",
            invoice_number: "A1",
            orders: [],
            homedesk_amount: null,
            homedesk_number: null,
            hint: "other_date",
            hint_value: "2026-03-31",
          }),
          row({
            result: "billing_only",
            invoice_number: "0012",
            orders: [],
            homedesk_amount: null,
            homedesk_number: null,
            hint: "leading_zeros",
            hint_value: "12",
          }),
          row({
            result: "billing_only",
            invoice_number: "A3",
            orders: [],
            homedesk_amount: null,
            homedesk_number: null,
            hint: "other_location",
          }),
        ]}
      />,
    );
    expect(
      screen.getByText(`HomeDesk has this number on ${formats.day("2026-03-31")}.`),
    ).toBeTruthy();
    expect(
      screen.getByText("HomeDesk has 12. Zeros at the front count as a difference."),
    ).toBeTruthy();
    expect(screen.getByText("HomeDesk has this number in another branch.")).toBeTruthy();
  });

  it("names the lines of a repeated number, and why a line could not be read", () => {
    const { rerender } = render(
      <ResultScreen
        upload={upload}
        kind="duplicate"
        page={1}
        formats={formats}
        rows={[
          row({ result: "duplicate", file_lines: Array.from({ length: 14 }, (_, i) => i + 2) }),
        ]}
      />,
    );
    expect(screen.getByText("2, 3, 4, 5, 6, 7, 8, 9, 10, 11 and 4 more")).toBeTruthy();
    rerender(
      <ResultScreen
        upload={upload}
        kind="duplicate"
        page={1}
        formats={formats}
        rows={[row({ result: "duplicate", billing_amount: null, problem: "amount_unreadable" })]}
      />,
    );
    expect(screen.getByText("The amount cannot be read")).toBeTruthy();
    rerender(
      <ResultScreen
        upload={upload}
        kind="unreadable"
        page={1}
        formats={formats}
        rows={[
          row({
            result: "unreadable",
            invoice_number: null,
            billing_amount: null,
            billing_on: null,
            problem: "number_missing",
            orders: [],
          }),
        ]}
      />,
    );
    expect(screen.getByText("No bill number")).toBeTruthy();
  });

  it("says when everything matches, and turns pages with the true total", () => {
    const all = {
      ...upload,
      amount_differs_count: 0,
      billing_only_count: 0,
      homedesk_only_count: 0,
      duplicate_count: 0,
      unreadable_count: 0,
      matched_count: 250,
    };
    render(
      <ResultScreen
        upload={all}
        kind="matched"
        page={2}
        formats={formats}
        rows={[row({ result: "matched" })]}
      />,
    );
    expect(screen.getByText("Everything matches: 250 bills, ₹9,500.00.")).toBeTruthy();
    expect(screen.getByText("101 to 200 of 250")).toBeTruthy();
    expect(screen.getByRole("link", { name: "Next" }).getAttribute("href")).toBe(
      "/money/matching/r1?show=matched&page=3",
    );
  });
});
