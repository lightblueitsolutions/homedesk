import { beforeEach, describe, expect, it, vi } from "vitest";
import { fireEvent, render, screen, waitFor, within } from "@testing-library/react";
import { useListPlace } from "./ui/list-place";
import type { RecurringResult } from "./model";
import {
  ITEM_ID,
  PLAN_ID,
  call,
  callPage,
  callRow,
  form,
  list,
  page,
  person,
  place,
  plan,
  row,
} from "./sample";

const push = vi.fn();
const refresh = vi.fn();
const router = { push, refresh, back: vi.fn() };
vi.mock("next/navigation", () => ({ useRouter: () => router }));

const { RecurringListScreen } = await import("./ui/RecurringListScreen");
const { ChooseCustomerScreen, PlanForm } = await import("./ui/PlanForm");
const { PlanScreen } = await import("./ui/PlanScreen");
const { CallScreen } = await import("./ui/CallScreen");
const { MaxMonthsPanel } = await import("./ui/MaxMonthsPanel");
const { JobRecurringPanel } = await import("./ui/JobRecurringPanel");
const { CustomerRecurringCard } = await import("./ui/CustomerRecurringCard");
const { ApprovalCard } = await import("./ui/ApprovalCard");

const tick = ["check", "box"].join("");
const noTicks = (c: HTMLElement) =>
  expect(c.querySelectorAll(`input[type=${tick}], [role=${tick}]`).length).toBe(0);
const ok = <T,>(data: T) => vi.fn(async () => ({ ok: true, data }) as RecurringResult<T>);
const refuse = (key: string) =>
  vi.fn(async () => ({ ok: false, errors: [key] }) as unknown as RecurringResult<never>);
const args = (f: unknown) => (f as { mock: { calls: unknown[][] } }).mock.calls.at(-1)!;

beforeEach(() => {
  push.mockClear();
  refresh.mockClear();
});

describe("the list", () => {
  const show = (more: Partial<Parameters<typeof RecurringListScreen>[0]> = {}) => {
    const actions = {
      refresh: vi.fn(async () => list([row({ id: "x", customer_name: "Later Example" })])),
      refreshCalls: vi.fn(async () => ({ rows: [callRow()], total: 1 })),
    };
    const view = render(
      <RecurringListScreen
        tab="list"
        view="all"
        branchId=""
        plans={list([
          row({ call_id: ITEM_ID, status: "awaiting_confirmation", next_on: null }),
          row({ id: "e7100000-0000-4000-8000-000000000002", is_ending: true }),
        ])}
        calls={null}
        canManage
        branches={[
          { id: place.north, name: "North" },
          { id: place.south, name: "South" },
        ]}
        workspaces={[{ id: place.home, name: "Deliveries" }]}
        countryCode="IN"
        actions={actions}
        {...more}
      />,
    );
    return { ...view, actions };
  };

  it("shows who, what, how often and the next date, with the open call one tap away", () => {
    const { container, actions } = show();
    const cards = screen.getAllByRole("listitem");
    expect(cards.length).toBe(2);
    expect(
      within(cards[0]!).getByRole("link", { name: "Record the call" }).getAttribute("href"),
    ).toBe(`/recurring/calls/${ITEM_ID}`);
    expect(within(cards[1]!).getByText("Every month on day 5")).toBeTruthy();
    expect(within(cards[1]!).getByText(/^Next: /)).toBeTruthy();
    expect(within(cards[1]!).getByText("Ending within 30 days")).toBeTruthy();
    expect(screen.getByRole("link", { name: "New recurring order" })).toBeTruthy();
    expect(actions.refresh).not.toHaveBeenCalled();
    noTicks(container);
  });

  it("asks the database when a filter changes, from the first page", async () => {
    const { actions } = show();
    fireEvent.change(screen.getByLabelText("Status"), { target: { value: "ending" } });
    fireEvent.change(screen.getByLabelText("What happens on each date"), {
      target: { value: "reminder" },
    });
    await screen.findByText("Later Example");
    expect(actions.refresh).toHaveBeenCalledTimes(1);
    expect(args(actions.refresh)[0]).toMatchObject({
      view: "ending",
      planType: "reminder",
      page: 1,
    });
  });

  it("without the right to manage there is no new button", () => {
    show({ canManage: false });
    expect(screen.queryByRole("link", { name: "New recurring order" })).toBeNull();
  });

  it("loads the calls when that part is opened, and says when nothing could be loaded", async () => {
    const { actions } = show();
    fireEvent.click(screen.getByRole("tab", { name: "Calls to make" }));
    expect(await screen.findByText("Ask the customer to say yes")).toBeTruthy();
    expect(actions.refreshCalls).toHaveBeenCalledWith({ mine: false, branchId: "" });
    actions.refresh.mockResolvedValueOnce(null as never);
    fireEvent.click(screen.getByRole("tab", { name: "Said no" }));
    expect((await screen.findByRole("alert")).textContent).toContain("could not be loaded");
    expect(args(actions.refresh)[0]).toMatchObject({ view: "declined" });
  });

  it("hands its filters to what stands under the customers who said no", async () => {
    const Under = () => <p>{JSON.stringify(useListPlace())}</p>;
    show({ tab: "declined", view: "declined", saidNoWhenAsked: <Under /> });
    expect(screen.getByText('{"branchId":"","workspaceId":"","search":""}')).toBeTruthy();
    fireEvent.change(screen.getByLabelText("Search"), { target: { value: "Example" } });
    expect(screen.getByText('{"branchId":"","workspaceId":"","search":"Example"}')).toBeTruthy();
    fireEvent.change(screen.getByLabelText("What happens on each date"), {
      target: { value: "reminder" },
    });
    expect(screen.getByText("null")).toBeTruthy();
  });

  it("a customer who said no shows why, and the call-back opens the usual call screen", () => {
    show({
      tab: "declined",
      view: "declined",
      plans: list([
        row({
          status: "declined",
          ended_at: "2027-01-03T06:00:00Z",
          declined_reason: "price",
          declined_reason_text: "Cheaper next door",
          call_back_on: "2027-03-01",
          call_id: ITEM_ID,
        }),
      ]),
    });
    expect(screen.getByText("Price")).toBeTruthy();
    expect(screen.getByText("Cheaper next door")).toBeTruthy();
    expect(screen.getByRole("link", { name: "Open the call-back" }).getAttribute("href")).toBe(
      `/follow-ups/${ITEM_ID}`,
    );
  });
});

describe("the form", () => {
  const show = (f = form(), more: { signerName?: string } = {}) => {
    const create = ok({ plan_id: PLAN_ID });
    const edit = ok({ plan_id: PLAN_ID });
    const view = render(<PlanForm form={f} create={create} edit={edit} {...more} />);
    return { ...view, create, edit };
  };

  it("chooses the customer first", async () => {
    const search = vi.fn(async () => [
      { id: person.customer, name: "Asha Example", mobile: "+919000000001" },
    ]);
    render(<ChooseCustomerScreen search={search} />);
    fireEvent.change(screen.getByRole("searchbox"), { target: { value: "Ash" } });
    fireEvent.click(await screen.findByRole("button", { name: /Asha Example/ }));
    expect(push).toHaveBeenCalledWith(`/recurring/new?customer=${person.customer}`);
  });

  it("opens ready filled, shows the first dates and saves with one tap once the need is written", async () => {
    const { create, container } = show();
    expect(screen.getByText("The first dates")).toBeTruthy();
    fireEvent.click(screen.getByRole("button", { name: "Save recurring order" }));
    expect((await screen.findByRole("alert")).textContent).toBe("Write what is needed.");
    expect(create).not.toHaveBeenCalled();
    fireEvent.change(screen.getByLabelText(/^What is needed/), { target: { value: "Ten boxes" } });
    fireEvent.click(screen.getByRole("button", { name: "Save recurring order" }));
    await waitFor(() => expect(push).toHaveBeenCalledWith(`/recurring/${PLAN_ID}`));
    expect(args(create)[0]).toBe(person.customer);
    expect(args(create)[1]).toMatchObject({
      needs_text: "Ten boxes",
      first_on: "2027-01-10",
      ends_on: "2028-01-10",
    });
    noTicks(container);
  });

  it("moves the last day and the day of the month with the first day, until they are set by hand", () => {
    show();
    const first = screen.getByLabelText(/^First day/);
    fireEvent.change(first, { target: { value: "2027-02-20" } });
    expect((screen.getByLabelText(/^Last day/) as HTMLInputElement).value).toBe("2028-02-20");
    expect((screen.getByLabelText(/^Day of the month/) as HTMLSelectElement).value).toBe("20");
    fireEvent.change(screen.getByLabelText(/^Last day/), { target: { value: "2027-09-01" } });
    fireEvent.change(first, { target: { value: "2027-03-15" } });
    expect((screen.getByLabelText(/^Last day/) as HTMLInputElement).value).toBe("2027-09-01");
  });

  it("offers the workspaces of the chosen location only", () => {
    show();
    const work = () =>
      Array.from((screen.getByLabelText(/^Workspace/) as HTMLSelectElement).options).map(
        (o) => o.text,
      );
    expect(work()).toEqual(["Deliveries"]);
    fireEvent.change(screen.getByLabelText(/^Branch/), { target: { value: place.north } });
    expect(work()).toEqual(["Visits", "Deliveries"]);
  });

  it("does not save for a customer who asked not to be contacted", () => {
    const f = form();
    f.customer = { ...f.customer!, stops_contact: true };
    show(f);
    expect(screen.getByRole("alert").textContent).toContain("asked not to be contacted");
    const save = screen.getByRole("button", { name: "Save recurring order" });
    expect((save as HTMLButtonElement).disabled).toBe(true);
  });

  it("a change needs a reason, keeps who offered it, and sends the version it was read at", async () => {
    const { edit } = show(form({ plan: plan({ signed_by_staff_id: "left" }) }), {
      signerName: "Somebody Who Left",
    });
    const signer = screen.getByLabelText(/^Offered by/) as HTMLSelectElement;
    expect(signer.disabled).toBe(true);
    expect(signer.selectedOptions[0]!.text).toBe("Somebody Who Left");
    expect(screen.queryByLabelText(/^Workspace/)).toBeNull();
    fireEvent.click(screen.getByRole("button", { name: "Save changes" }));
    expect((await screen.findByRole("alert")).textContent).toContain("Write the reason");
    fireEvent.change(screen.getByLabelText(/^Why is it changed/), {
      target: { value: "Needs more" },
    });
    fireEvent.click(screen.getByRole("button", { name: "Save changes" }));
    await waitFor(() => expect(edit).toHaveBeenCalled());
    expect(args(edit).slice(0, 3)).toEqual([PLAN_ID, 3, "Needs more"]);
  });
});

describe("one recurring order", () => {
  const show = (p = page(), over: Record<string, unknown> = {}) => {
    const actions = {
      setState: ok({ plan_id: PLAN_ID, open_orders: 1 }),
      changeDate: ok({ plan_id: PLAN_ID }),
      call: ok({ plan_id: PLAN_ID, status: "active" as const, next_on: null }),
      finish: ok({}),
      openMessage: ok({ text: "Hi", empty: [], number: "919000000001", template_name: "x" }),
      file: {
        prepare: vi.fn(),
        finish: ok({ plan_id: PLAN_ID }),
        remove: ok({ plan_id: PLAN_ID }),
        link: vi.fn(async () => "https://files.invalid/x"),
      },
      ...over,
    };
    const view = render(
      <PlanScreen
        page={p}
        countryCode="IN"
        timeZone="Asia/Kolkata"
        actions={actions as unknown as Parameters<typeof PlanScreen>[0]["actions"]}
      />,
    );
    return { ...view, actions };
  };
  const askReason = async (button: string | RegExp, confirm: string, reason = "On holiday") => {
    fireEvent.click(screen.getByRole("button", { name: button }));
    const dialog = within(screen.getByRole("dialog"));
    const save = dialog.getByRole("button", { name: confirm }) as HTMLButtonElement;
    expect(save.disabled).toBe(true);
    fireEvent.change(dialog.getByLabelText(/^Reason/), { target: { value: reason } });
    return { dialog, save };
  };

  it("tells both days of a date that moved, and why", () => {
    const { container } = show();
    expect(screen.getByText(/, moved from /)).toBeTruthy();
    expect(screen.getByText(/ is a closed day$/)).toBeTruthy();
    expect(screen.getByText(/: skipped$/)).toBeTruthy();
    expect(screen.getByText("On holiday · by Demo Desk")).toBeTruthy();
    expect(screen.getByText("And 7 more dates until the last day.")).toBeTruthy();
    expect(screen.getByText(/^For .*, planned for /)).toBeTruthy();
    noTicks(container);
  });

  it("pauses, skips and moves only with a reason", async () => {
    const { actions } = show();
    const pause = await askReason("Pause", "Pause");
    fireEvent.click(pause.save);
    await waitFor(() => expect(screen.queryByRole("dialog")).toBeNull());
    expect(args(actions.setState).slice(0, 3)).toEqual([PLAN_ID, "pause", "On holiday"]);
    const skip = await askReason(/^Skip .*Feb/, "Skip this date");
    fireEvent.click(skip.save);
    await waitFor(() => expect(screen.queryByRole("dialog")).toBeNull());
    expect(args(actions.changeDate).slice(0, 4)).toEqual([
      PLAN_ID,
      "2027-02-05",
      null,
      "On holiday",
    ]);
    const move = await askReason(/^Move .*Feb/, "Move this date");
    expect(move.save.disabled).toBe(true);
    fireEvent.change(move.dialog.getByLabelText(/^New date/), { target: { value: "2027-02-09" } });
    fireEvent.click(move.save);
    await waitFor(() => expect(screen.queryByRole("dialog")).toBeNull());
    expect(args(actions.changeDate)[2]).toBe("2027-02-09");
    expect(refresh).toHaveBeenCalledTimes(3);
  });

  it("keeps the question open with the refusal when the database says no", async () => {
    show(page(), { changeDate: refuse("date_closed") });
    const move = await askReason(/^Move .*Feb/, "Move this date");
    fireEvent.change(move.dialog.getByLabelText(/^New date/), { target: { value: "2027-02-07" } });
    fireEvent.click(move.save);
    expect((await move.dialog.findByRole("alert")).textContent).toContain("closed on that day");
    expect(refresh).not.toHaveBeenCalled();
  });

  it("only looks when the person may not manage it", () => {
    show(page({ can_manage: false }));
    for (const name of ["Pause", "Stop for good", /^Skip/, /^Move/, "Add a photo or document"])
      expect(screen.queryByRole("button", { name })).toBeNull();
    expect(screen.queryByRole("link", { name: "Change" })).toBeNull();
  });

  it("an ended one offers no change, and says why it ended", () => {
    show(
      page({
        plan: plan({
          status: "cancelled",
          ended_at: "2027-01-08T06:00:00Z",
          end_reason: "Moved away",
        }),
        coming: [],
        more: 0,
      }),
    );
    expect(screen.queryByRole("button", { name: "Pause" })).toBeNull();
    expect(screen.getByText(/Why: Moved away/)).toBeTruthy();
    expect(screen.queryByText("Coming dates")).toBeNull();
    expect(screen.getByRole("button", { name: "Write that it has ended" })).toBeTruthy();
  });

  it("a paused one says who paused it and offers Resume", () => {
    show(page({ plan: plan({ status: "paused", pause_kind: "unreachable" }) }));
    expect(screen.getByText(/did not answer 3 calls in a row/)).toBeTruthy();
    expect(screen.getByRole("button", { name: "Resume" })).toBeTruthy();
    expect(screen.getByText("Nothing is made while it is paused.")).toBeTruthy();
  });

  it("finishes a task that needs no call, and opens a call on its own screen", async () => {
    const { actions } = show(
      page({
        items: [
          { id: "i1", kind: "recurring_problem", due_at: "2027-01-09T04:30:00Z", note: "late" },
          { id: "i2", kind: "reminder_plan_call", due_at: "2027-01-09T04:30:00Z", note: null },
        ],
      }),
    );
    expect(screen.getByText(/The date had passed before the order could be made/)).toBeTruthy();
    expect(screen.getByRole("link", { name: "Open" }).getAttribute("href")).toBe(
      "/recurring/calls/i2",
    );
    fireEvent.click(screen.getByRole("button", { name: "Done" }));
    await waitFor(() => expect(refresh).toHaveBeenCalled());
    expect(args(actions.finish)[0]).toBe("i1");
  });

  it("a reminder call that became an order leads to it", () => {
    const made_order = { id: "j9", job_number: "HD-000009" };
    show(
      page({
        calls: [
          call({
            call_purpose: "reminder",
            for_on: "2027-01-05",
            outcome: "confirmed",
            made_order,
          }),
        ],
      }),
    );
    expect(screen.getByRole("link", { name: "HD-000009" }).getAttribute("href")).toBe("/jobs/j9");
  });

  it("writes the history in words", () => {
    const at = "2027-01-02T06:00:00Z";
    const h = { affected_on: null, new_on: null, reason: null, details: {}, at, by: "Demo Desk" };
    show(
      page({
        history: [
          { ...h, id: "1", change_kind: "edit", details: { needs_text: ["a", "b"] } },
          { ...h, id: "2", change_kind: "auto_pause", details: { kind: "no_contact" }, by: null },
          {
            ...h,
            id: "3",
            change_kind: "date_missed",
            affected_on: "2027-01-05",
            details: { why: "paused" },
          },
        ],
      }),
    );
    expect(screen.getByText("Changed: what is needed")).toBeTruthy();
    expect(
      screen.getByText("Paused by HomeDesk: Paused: the customer asked not to be contacted."),
    ).toBeTruthy();
    expect(screen.getByText(/^No order for .*: it was paused$/)).toBeTruthy();
  });
});

describe("one call", () => {
  const show = (c = callPage(), over: Record<string, unknown> = {}) => {
    const save = ok({ plan_id: PLAN_ID, status: "active" as const, next_on: null });
    const finish = ok({});
    const openMessage = ok({ text: "Hi", empty: [], number: "919000000001", template_name: "x" });
    const view = render(
      <CallScreen
        call={c}
        countryCode="IN"
        timeZone="Asia/Kolkata"
        canMakeOrder
        save={save}
        finish={finish}
        openMessage={openMessage}
        {...over}
      />,
    );
    return { ...view, save, finish, openMessage };
  };
  const pick = (name: string) => fireEvent.click(screen.getByRole("button", { name }));

  it("saves a yes with two taps", async () => {
    const { save, container } = show();
    pick("Customer said yes");
    pick("Save the call");
    await waitFor(() => expect(refresh).toHaveBeenCalled());
    expect(args(save)[0]).toEqual({
      itemId: ITEM_ID,
      planId: null,
      outcome: "confirmed",
      declinedReason: null,
      reason: "",
      nextCallAt: null,
      callBackOn: "",
    });
    noTicks(container);
  });

  it("a no needs its reason, and the customer's words when it is another reason", async () => {
    const { save } = show();
    pick("Customer said no");
    pick("Save the call");
    expect((await screen.findByRole("alert")).textContent).toContain("Write the reason");
    fireEvent.change(screen.getByLabelText(/^Why not/), { target: { value: "other" } });
    fireEvent.click(await screen.findByRole("button", { name: "Save the call" }));
    await screen.findByRole("button", { name: "Save the call" });
    expect(save).not.toHaveBeenCalled();
    fireEvent.change(screen.getByLabelText(/^In the customer's words/), {
      target: { value: "Moving soon" },
    });
    fireEvent.change(screen.getByLabelText(/^Call back on/), { target: { value: "2027-06-01" } });
    pick("Save the call");
    await waitFor(() => expect(save).toHaveBeenCalled());
    expect(args(save)[0]).toMatchObject({
      outcome: "declined",
      declinedReason: "other",
      reason: "Moving soon",
      callBackOn: "2027-06-01",
    });
  });

  it("call again later sends the chosen time in the company's time zone", async () => {
    const { save } = show();
    pick("Call again later");
    fireEvent.change(screen.getByLabelText(/^Call again at/), {
      target: { value: "2027-01-12T10:00" },
    });
    pick("Save the call");
    await waitFor(() => expect(save).toHaveBeenCalled());
    expect((args(save)[0] as { nextCallAt: string }).nextCallAt).toContain("2027-01-12T04:30:00");
  });

  it("counts unanswered calls, but not once the recurring order has ended", () => {
    const at = (status: "active" | "expired") =>
      callPage({
        kind: "reminder_plan_call",
        plan: { ...callPage().plan, status, unreachable_in_row: 2 },
      });
    const { unmount } = show(at("active"));
    expect(screen.getByText(/2 of 3 calls without an answer/)).toBeTruthy();
    unmount();
    show(at("expired"));
    expect(screen.queryByText(/of 3 calls/)).toBeNull();
    expect(screen.getByRole("button", { name: "No answer" })).toBeTruthy();
  });

  it("a reminder call opens the order form on a yes, only for who may make orders", () => {
    const reminder = callPage({ kind: "reminder_plan_call" });
    const { unmount } = show(reminder);
    expect(screen.getByRole("link", { name: "Yes, make the order now" }).getAttribute("href")).toBe(
      `/follow-ups/${ITEM_ID}/convert`,
    );
    expect(screen.getByRole("button", { name: "Yes, but no order now" })).toBeTruthy();
    unmount();
    show(reminder, { canMakeOrder: false });
    expect(screen.queryByRole("link", { name: "Yes, make the order now" })).toBeNull();
  });

  it("a reminder call names the date it is about, not the one after (DL-6110)", () => {
    const c = callPage({ kind: "reminder_plan_call", for_on: "2027-01-05" });
    c.plan = { ...c.plan, status: "active", plan_type: "reminder", next_on: "2027-02-05" };
    show(c);
    expect(screen.getByText("About the date").nextSibling?.textContent).toMatch(/5 Jan/);
    expect(screen.queryByText("Next date")).toBeNull();
  });

  it("a finished confirm call offers the message once, and no call buttons", () => {
    const c = callPage({ status: "done", outcome: "confirmed" });
    c.plan = { ...c.plan, status: "active" };
    c.calls = [call({ outcome: "confirmed" })];
    show(c);
    expect(screen.queryByText("What did the customer say?")).toBeNull();
    expect(screen.getByRole("button", { name: "Write that it is confirmed" })).toBeTruthy();
    expect(screen.queryByRole("link", { name: "Open the recurring order" })).toBeNull();
  });

  it("opens WhatsApp inside the tap; a blocked window is said, not hidden", async () => {
    const tab = { opener: {}, location: { href: "" }, close: vi.fn() };
    const open = vi.spyOn(window, "open").mockReturnValueOnce(tab as never);
    const c = callPage({ kind: "plan_expired_message" });
    const { openMessage } = show(c);
    pick("Write that it has ended");
    expect(open).toHaveBeenCalledTimes(1);
    expect(await screen.findByText("WhatsApp opened with the text.")).toBeTruthy();
    expect(tab.location.href).toBe("https://wa.me/919000000001?text=Hi");
    expect(args(openMessage).slice(0, 2)).toEqual([{ itemId: ITEM_ID }, "plan_ended"]);
    open.mockReturnValueOnce(null);
    pick("Write that it has ended");
    expect(await screen.findByText(/WhatsApp could not open/)).toBeTruthy();
    open.mockRestore();
  });
});

describe("the approval photo or document", () => {
  const actions = () => ({
    prepare: vi.fn(),
    finish: ok({ plan_id: PLAN_ID }),
    remove: ok({ plan_id: PLAN_ID }),
    link: vi.fn(async () => null),
  });
  it("refuses a wrong kind and a file that is too large before anything is sent", async () => {
    const a = actions();
    render(<ApprovalCard planId={PLAN_ID} file={null} canChange actions={a} />);
    const input = screen.getByLabelText("Approval photo or document");
    fireEvent.change(input, {
      target: { files: [new File(["x"], "a.txt", { type: "text/plain" })] },
    });
    expect((await screen.findByRole("alert")).textContent).toContain("Choose a photo");
    const big = new File(["x"], "a.pdf", { type: "application/pdf" });
    Object.defineProperty(big, "size", { value: 5 * 1024 * 1024 + 1 });
    fireEvent.change(input, { target: { files: [big] } });
    expect((await screen.findByRole("alert")).textContent).toContain("larger than 5 MB");
    expect(a.prepare).not.toHaveBeenCalled();
  });
  it("says so when the file cannot be opened", async () => {
    const tab = { opener: {}, location: { href: "" }, close: vi.fn() };
    const open = vi.spyOn(window, "open").mockReturnValueOnce(tab as never);
    const file = {
      id: "f1",
      file_name: "yes.pdf",
      mime_type: "application/pdf",
      storage_path: "t/x.pdf",
      at: "2027-01-02T06:00:00Z",
    };
    render(<ApprovalCard planId={PLAN_ID} file={file} canChange={false} actions={actions()} />);
    fireEvent.click(screen.getByRole("button", { name: "Open" }));
    expect((await screen.findByRole("alert")).textContent).toContain("could not be opened");
    expect(tab.close).toHaveBeenCalled();
    expect(screen.queryByRole("button", { name: "Remove" })).toBeNull();
    open.mockRestore();
  });
});

describe("on other pages", () => {
  it("an order says which recurring order made it, or offers to repeat it", () => {
    const { rerender, container } = render(
      <JobRecurringPanel jobId="j1" planId={PLAN_ID} plannedOn="2027-01-05" canRepeat={false} />,
    );
    expect(screen.getByText(/^Made by a recurring order, planned for /)).toBeTruthy();
    rerender(<JobRecurringPanel jobId="j1" planId={null} plannedOn={null} canRepeat />);
    expect(screen.getByRole("link", { name: "Make this repeat" }).getAttribute("href")).toBe(
      "/recurring/new?job=j1",
    );
    rerender(<JobRecurringPanel jobId="j1" planId={null} plannedOn={null} canRepeat={false} />);
    expect(container.textContent).toBe("");
  });

  it("the customer page lists them and starts a new one", () => {
    render(<CustomerRecurringCard customerId="c1" plans={list([row()])} canManage />);
    expect(screen.getByRole("link", { name: "Ten boxes" }).getAttribute("href")).toBe(
      `/recurring/${PLAN_ID}`,
    );
    expect(screen.getByRole("link", { name: "New recurring order" }).getAttribute("href")).toBe(
      "/recurring/new?customer=c1",
    );
  });

  it("the longest time is from 1 to 60 months and only the Owner changes it", async () => {
    const save = ok({ months: 6 });
    const { unmount } = render(<MaxMonthsPanel months={12} canEdit save={save} />);
    const box = screen.getByLabelText(/^Longest time, in months/);
    fireEvent.change(box, { target: { value: "61" } });
    fireEvent.click(screen.getByRole("button", { name: "Save longest time" }));
    expect((await screen.findByRole("alert")).textContent).toContain("from 1 to 60");
    fireEvent.change(box, { target: { value: "6" } });
    fireEvent.click(screen.getByRole("button", { name: "Save longest time" }));
    await waitFor(() => expect(save).toHaveBeenCalled());
    expect(args(save)[0]).toBe(6);
    unmount();
    render(<MaxMonthsPanel months={12} canEdit={false} save={save} />);
    expect(screen.queryByRole("button", { name: "Save longest time" })).toBeNull();
  });
});
