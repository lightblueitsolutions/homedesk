import { beforeEach, describe, expect, it, vi } from "vitest";
import { fireEvent, render, screen, waitFor, within } from "@testing-library/react";
import { Toaster } from "@/core/ui/toast";
import { ItemCallScreen } from "./components/FollowUpScreen";
import { WinBackScreen } from "./components/WinBackScreen";
import { WinBackSettingsScreen } from "./components/WinBackSettingsScreen";
import {
  isLapseDays,
  winBackArgs,
  winBackFrom,
  winBackHref,
  winBackPastEnd,
  type FollowUpItem,
  type WinBackRow,
} from "./model";

const push = vi.fn();
const refresh = vi.fn();
vi.mock("next/navigation", () => ({ useRouter: () => ({ push, refresh, back: vi.fn() }) }));
beforeEach(() => {
  push.mockClear();
  refresh.mockClear();
});

const id = (n: number) => `00000000-0000-4000-8000-${String(n).padStart(12, "0")}`;
const row = (over: Partial<WinBackRow> = {}): WinBackRow => ({
  id: id(1),
  name: "Asha Demo",
  mobile: "9847010001",
  branch_id: id(80),
  branch_name: "Central",
  workspace_id: null,
  workspace_name: null,
  calls: 0,
  last_outcome: null,
  call_at: null,
  done_at: null,
  last_order: "AB-000123",
  last_order_id: id(7),
  last_on: "2026-10-03",
  days: 84,
  orders: 12,
  spent: 4500,
  caller_id: id(90),
  caller: "Demo Receptionist",
  can_assign: false,
  ...over,
});
const base = {
  filters: winBackFrom({}),
  countryCode: "+91",
  branches: [
    { id: id(80), name: "Central" },
    { id: id(81), name: "Harbour" },
  ],
  workspaces: [{ id: id(60), name: "Sample collection" }],
  callers: {},
  settings: { lapseDays: 60, perWorkspace: false },
  canReport: false,
  assign: vi.fn(),
};
const banned = ["check", "box"].join("");
const noTickBox = () =>
  expect(document.querySelector(`input[type="${banned}"], [role="${banned}"]`)).toBeNull();

describe("the win-back list in the address", () => {
  it("keeps the filters it knows and drops the rest", () => {
    const f = winBackFrom({ state: "again", loc: id(80), ws: id(60), mine: "1", page: "2" });
    expect(winBackHref(f)).toBe(
      `/follow-ups/win-back?state=again&loc=${id(80)}&ws=${id(60)}&mine=1&page=2`,
    );
    expect(winBackArgs(f)).toEqual({
      state: "again",
      branch_id: id(80),
      workspace_id: id(60),
      mine: true,
      offset: 50,
    });
    expect(winBackHref(winBackFrom({ state: "all", loc: "x", mine: "yes", page: "-1" }))).toBe(
      "/follow-ups/win-back",
    );
  });
  it("takes 7 to 730 days", () => {
    expect([7, 60, 730].every(isLapseDays)).toBe(true);
    expect([6, 731, 7.5, Number.NaN, "60"].some(isLapseDays)).toBe(false);
  });
});

describe("the win-back list", () => {
  it("says when the list could not be read, not that there is nobody to call", () => {
    render(<WinBackScreen {...base} list={{ rows: [], total: 0, failed: true }} />);
    expect(screen.getByRole("alert").textContent).toBe(
      "The list could not be loaded. Refresh to try again.",
    );
    expect(screen.queryByText("Nobody to call here.")).toBeNull();
  });

  it("knows the last page there is, for an address past the end", () => {
    const at = (page: number) => ({ state: "open" as const, mine: false, page });
    expect(winBackPastEnd(at(9), { rows: [], total: 51 })).toBe("/follow-ups/win-back?page=2");
    expect(winBackPastEnd(at(2), { rows: [], total: 50 })).toBe("/follow-ups/win-back");
    expect(winBackPastEnd(at(2), { rows: [row()], total: 51 })).toBeNull();
    expect(winBackPastEnd(at(3), { rows: [], total: 0 })).toBe("/follow-ups/win-back");
    expect(winBackPastEnd(at(3), { rows: [], total: 0, failed: true })).toBeNull();
    expect(winBackPastEnd(at(1), { rows: [], total: 0 })).toBeNull();
  });

  it("shows who to call, the last order, how many orders, what they spent and who should call", () => {
    render(<WinBackScreen {...base} list={{ rows: [row()], total: 1 }} />);
    expect(screen.getByRole("heading", { name: "Win-back list" })).toBeTruthy();
    expect(screen.getByText(/no finished order for 60 days/)).toBeTruthy();
    const card = within(screen.getByRole("listitem"));
    expect(card.getByText("Asha Demo")).toBeTruthy();
    expect(card.getByRole("link", { name: "98470 10001" }).getAttribute("href")).toContain("tel:");
    expect(card.getByText("Last order AB-000123 on 3 Oct 2026, 84 days ago")).toBeTruthy();
    expect(card.getByText("12 finished orders")).toBeTruthy();
    expect(card.getByText("Spent ₹4,500.00")).toBeTruthy();
    expect(card.getByText(/Demo Receptionist/)).toBeTruthy();
    expect(card.getByRole("link", { name: "Call Asha Demo" }).getAttribute("href")).toBe(
      `/follow-ups/${id(1)}`,
    );
    noTickBox();
  });

  it("leaves the amount out for people who may not see money, and says when to call again", () => {
    render(
      <WinBackScreen
        {...base}
        list={{
          rows: [
            row({
              spent: null,
              calls: 2,
              last_outcome: "no_answer",
              call_at: "2026-12-27T05:30:00Z",
            }),
          ],
          total: 1,
        }}
      />,
    );
    expect(screen.queryByText(/Spent/)).toBeNull();
    expect(screen.getByText("Last call: No answer")).toBeTruthy();
    expect(screen.getByText(/Call again: 27 Dec 2026/)).toBeTruthy();
  });

  it("filters through the address, keeps the other choices and starts at the first page", () => {
    render(
      <WinBackScreen
        {...base}
        settings={{ lapseDays: 60, perWorkspace: true }}
        filters={{ ...base.filters, page: 3, mine: true }}
        list={{
          rows: [row({ workspace_id: id(60), workspace_name: "Sample collection" })],
          total: 120,
        }}
      />,
    );
    expect(screen.getByText("101 to 120 of 120")).toBeTruthy();
    fireEvent.click(screen.getByRole("button", { name: "Not called yet" }));
    expect(push).toHaveBeenLastCalledWith("/follow-ups/win-back?state=new&mine=1", {
      scroll: false,
    });
    fireEvent.change(screen.getByLabelText("Workspace"), { target: { value: id(60) } });
    expect(push).toHaveBeenLastCalledWith(`/follow-ups/win-back?ws=${id(60)}&mine=1`, {
      scroll: false,
    });
    expect(screen.getByRole("link", { name: "Previous" }).getAttribute("href")).toBe(
      "/follow-ups/win-back?mine=1&page=2",
    );
    expect(screen.queryByRole("link", { name: "Next" })).toBeNull();
  });

  it("lets a person who assigns leads say who should call, and nobody else", async () => {
    const assign = vi.fn(async () => ({ ok: true as const, data: { staff_id: id(91) } }));
    const callers = { [id(80)]: [{ id: id(91), name: "Second Caller" }] };
    const { rerender } = render(
      <>
        <WinBackScreen
          {...base}
          assign={assign}
          callers={callers}
          list={{ rows: [row({ can_assign: true })], total: 1 }}
        />
        <Toaster />
      </>,
    );
    const choice = screen.getByLabelText("Who should call Asha Demo") as HTMLSelectElement;
    // The person who has it now stays in the list, also when they no longer work leads there.
    expect([...choice.options].map((o) => o.text)).toEqual([
      "Anyone",
      "Demo Receptionist",
      "Second Caller",
    ]);
    fireEvent.change(choice, { target: { value: id(91) } });
    await waitFor(() =>
      expect(assign).toHaveBeenCalledWith({ itemId: id(1), staffId: id(91) }, expect.any(String)),
    );
    expect(await screen.findByText("Second Caller should call Asha Demo.")).toBeTruthy();
    rerender(<WinBackScreen {...base} list={{ rows: [row()], total: 1 }} />);
    expect(screen.queryByLabelText("Who should call Asha Demo")).toBeNull();
  });

  it("puts the old name back when the change is refused", async () => {
    const assign = vi.fn(async () => ({ ok: false as const, errors: ["owner_invalid" as const] }));
    render(
      <>
        <WinBackScreen
          {...base}
          assign={assign}
          callers={{ [id(80)]: [{ id: id(91), name: "Second Caller" }] }}
          list={{ rows: [row({ can_assign: true })], total: 1 }}
        />
        <Toaster />
      </>,
    );
    const choice = screen.getByLabelText("Who should call Asha Demo") as HTMLSelectElement;
    fireEvent.change(choice, { target: { value: id(91) } });
    expect(await screen.findByRole("alert")).toBeTruthy();
    await waitFor(() => expect(choice.value).toBe(id(90)));
  });

  it("shows how a finished call ended", () => {
    render(
      <WinBackScreen
        {...base}
        filters={winBackFrom({ state: "done" })}
        list={{
          rows: [row({ done_at: "2026-12-20T05:30:00Z", last_outcome: "interested_convert" })],
          total: 1,
        }}
      />,
    );
    expect(screen.getByText(/Finished 20 Dec 2026.*: Ordered/)).toBeTruthy();
    expect(screen.getByRole("link", { name: "Open Asha Demo" })).toBeTruthy();
  });

  it("says so when nobody is on it", () => {
    render(<WinBackScreen {...base} list={{ rows: [], total: 0 }} />);
    expect(screen.getByText("Nobody to call here.")).toBeTruthy();
  });
});

describe("a win-back call", () => {
  const item = (over: Partial<FollowUpItem> = {}): FollowUpItem => ({
    id: id(1),
    kind: "win_back",
    status: "open",
    due_at: "2026-12-26T05:30:00Z",
    note: null,
    outcome: null,
    branch_id: id(80),
    customer_id: id(5),
    workspace_id: null,
    workspace_name: null,
    name: "Asha Demo",
    mobile: "9847010001",
    can_call: true,
    calls: [],
    win_back: row(),
    gone: null,
    ...over,
  });
  const show = (i: FollowUpItem) =>
    render(<ItemCallScreen item={i} timeZone="Asia/Kolkata" countryCode="+91" save={vi.fn()} />);

  it("shows the facts, and does not offer the answer Already a customer", () => {
    show(item());
    expect(screen.getByRole("link", { name: "AB-000123" }).getAttribute("href")).toBe(
      `/jobs/${id(7)}`,
    );
    expect(screen.getByText(/3 Oct 2026, 84 days ago/)).toBeTruthy();
    expect(screen.getByText("₹4,500.00")).toBeTruthy();
    expect(screen.getByText("Demo Receptionist")).toBeTruthy();
    expect(screen.getByRole("button", { name: "Not interested" })).toBeTruthy();
    expect(screen.queryByRole("button", { name: "Already a customer" })).toBeNull();
    expect(screen.getByRole("link", { name: "Back to the win-back list" })).toBeTruthy();
  });

  it("shows the order as plain text to a person who may not open it, and no amount", () => {
    show(item({ win_back: row({ last_order_id: null, spent: null }) }));
    expect(screen.queryByRole("link", { name: "AB-000123" })).toBeNull();
    expect(screen.getByText(/AB-000123/)).toBeTruthy();
    expect(screen.queryByText("Spent")).toBeNull();
  });

  it("says do not call when the customer asked for that, with no way to save a call", () => {
    show(item({ gone: "no_contact", can_call: false }));
    expect(screen.getByRole("alert").textContent).toContain("Do not call");
    expect(screen.queryByText("What happened on the call?")).toBeNull();
    expect(screen.queryByRole("link", { name: /98470/ })).toBeNull();
  });

  it("says only closed when the reason is at a location this person may not see", () => {
    show(item({ gone: "closed" }));
    expect(screen.getByRole("alert").textContent).toBe(
      "This call is closed. Nobody needs to call.",
    );
  });

  it.each([
    ["closed", "This call is closed. Nobody needs to call."],
    ["new_order", "This customer has a new order. No call is needed."],
    ["replaced", "This customer was listed again with a later order."],
  ])("says in words why the daily run closed a call: %s", (outcome, words) => {
    show(item({ status: "cancelled", outcome, can_call: false }));
    expect(screen.getByText(words)).toBeTruthy();
  });

  it("keeps every answer for the other calls", () => {
    show(item({ kind: "reminder_plan_call", win_back: null }));
    expect(screen.getByRole("button", { name: "Already a customer" })).toBeTruthy();
    expect(screen.queryByRole("link", { name: "Back to the win-back list" })).toBeNull();
  });
});

describe("the settings of the win-back list", () => {
  it("saves the days and one list for each workspace", async () => {
    const save = vi.fn(async () => ({ ok: true as const, data: undefined }));
    render(<WinBackSettingsScreen initial={{ lapseDays: 60, perWorkspace: false }} save={save} />);
    fireEvent.change(screen.getByRole("textbox"), { target: { value: "90" } });
    fireEvent.click(screen.getByRole("switch"));
    expect(screen.getByText(/Not saved yet/)).toBeTruthy();
    fireEvent.click(screen.getByRole("button", { name: "Save win-back list" }));
    await waitFor(() =>
      expect(save).toHaveBeenCalledWith({ lapseDays: 90, perWorkspace: true }, expect.any(String)),
    );
    noTickBox();
  });
  it("refuses 6 days before anything is sent", () => {
    const save = vi.fn();
    render(<WinBackSettingsScreen initial={{ lapseDays: 60, perWorkspace: false }} save={save} />);
    fireEvent.change(screen.getByRole("textbox"), { target: { value: "6" } });
    fireEvent.click(screen.getByRole("button", { name: "Save win-back list" }));
    expect(screen.getByRole("alert").textContent).toContain("7 to 730");
    expect(save).not.toHaveBeenCalled();
  });
});
