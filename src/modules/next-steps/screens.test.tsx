import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { act, fireEvent, render, screen, waitFor, within } from "@testing-library/react";
import type { DeclinedList, NextStepResult, RulesPage } from "./model";
import { ListPlace, type ListPlaceValue } from "@/modules/recurring/ui/list-place";
import { JOB, RULE, RULE_2, TEMPLATE, WORKSPACE, WORKSPACE_2, rule, step, steps } from "./sample";

const refresh = vi.fn();
const router = { push: vi.fn(), refresh, back: vi.fn() };
vi.mock("next/navigation", () => ({ useRouter: () => router }));

const { NextStepPanel } = await import("./ui/NextStepPanel");
const { NextStepRulesScreen } = await import("./ui/NextStepRulesScreen");
const { DeclinedWhenAsked } = await import("./ui/DeclinedWhenAsked");

const tick = ["check", "box"].join("");
const noTicks = (c: HTMLElement) =>
  expect(c.querySelectorAll(`input[type=${tick}], [role=${tick}]`).length).toBe(0);
const press = (name: string | RegExp) => fireEvent.click(screen.getByRole("button", { name }));
const args = (f: unknown) => (f as { mock: { calls: unknown[][] } }).mock.calls.at(-1)!;

beforeEach(() => {
  refresh.mockClear();
  window.sessionStorage.clear();
});
afterEach(() => vi.restoreAllMocks());

describe("the suggestion", () => {
  const show = (
    data: Parameters<typeof NextStepPanel>[0]["data"],
    more: Partial<Parameters<typeof NextStepPanel>[0]> = {},
  ) => {
    const answer = vi.fn(async (): Promise<NextStepResult> => ({ ok: true }));
    const openMessage = vi.fn(async () => ({
      ok: true as const,
      data: { text: "Shall we bring it every month?", url: "https://wa.me/1", empty: [] },
    }));
    const props = { about: { jobId: JOB }, actions: { answer, openMessage }, data, ...more };
    const view = render(<NextStepPanel {...(props as Parameters<typeof NextStepPanel>[0])} />);
    return { answer, openMessage, ...view, props };
  };
  const dialog = () => screen.queryByRole("dialog");

  it("opens by itself with what to say, and can be closed", async () => {
    const { answer, container } = show(steps());
    expect(await screen.findByText("Offer it every month")).toBeTruthy();
    noTicks(container);
    press("Answer later");
    expect(dialog()).toBeNull();
    expect(answer).not.toHaveBeenCalled();
    // It stays within reach on the page.
    press("Answer");
    expect(dialog()).not.toBeNull();
  });

  it("does not come up again by itself once it was closed", async () => {
    const first = show(steps());
    await screen.findByRole("dialog");
    press("Answer later");
    first.unmount();
    show(steps());
    expect(await screen.findByRole("button", { name: "Answer" })).toBeTruthy();
    expect(dialog()).toBeNull();
  });

  it("shows nothing when there is nothing to suggest", () => {
    const { container } = show(null);
    expect(container.textContent).toBe("");
  });

  it("writes down that the customer said no, with the reason and a day to call back", async () => {
    const { answer } = show(steps());
    await screen.findByRole("dialog");
    press("The customer said no");
    press("Save");
    expect(await screen.findByText("Choose why the customer said no.")).toBeTruthy();
    expect(answer).not.toHaveBeenCalled();
    fireEvent.change(screen.getByLabelText(/Why/), { target: { value: "other" } });
    fireEvent.change(screen.getByLabelText(/In words/), { target: { value: "Buys elsewhere" } });
    fireEvent.change(screen.getByLabelText(/Call back on/), { target: { value: "2027-02-01" } });
    press("Save");
    await waitFor(() => expect(answer).toHaveBeenCalledTimes(1));
    expect(args(answer).slice(0, 3)).toEqual([
      { jobId: JOB },
      RULE,
      {
        answer: "customer_declined",
        declinedReason: "other",
        reasonText: "Buys elsewhere",
        callBackOn: "2027-02-01",
        callOn: "",
      },
    ]);
    await waitFor(() => expect(dialog()).toBeNull());
    expect(refresh).toHaveBeenCalled();
  });

  it("asks for no day to call back when none can be made", async () => {
    show(steps(step({ can_call_back: false })));
    await screen.findByRole("dialog");
    press("The customer said no");
    expect(screen.queryByLabelText(/Call back on/)).toBeNull();
  });

  it("stays until it is answered where the workspace asks for an answer", async () => {
    const { answer } = show(steps(step({ must_answer: true })));
    const box = await screen.findByRole("dialog");
    expect(screen.queryByRole("button", { name: "Answer later" })).toBeNull();
    fireEvent.keyDown(document, { key: "Escape" });
    expect(box.isConnected).toBe(true);
    press("Not now");
    await waitFor(() => expect(args(answer)[2]).toMatchObject({ answer: "not_now" }));
    await waitFor(() => expect(dialog()).toBeNull());
  });

  it("never holds anybody while the network is away", async () => {
    vi.spyOn(window.navigator, "onLine", "get").mockReturnValue(false);
    show(steps(step({ must_answer: true })));
    await screen.findByRole("dialog");
    press("Answer later");
    expect(dialog()).toBeNull();
  });

  it("nor when the answer does not arrive", async () => {
    show(steps(step({ must_answer: true })), {
      actions: { answer: vi.fn().mockRejectedValue(new TypeError("fetch")), openMessage: null },
    });
    await screen.findByRole("dialog");
    press("Not now");
    expect((await screen.findByRole("alert")).textContent).toContain("did not reach HomeDesk");
    press("Answer later");
    expect(dialog()).toBeNull();
  });

  it("nor when it was refused for a reason they can't repair", async () => {
    const answer = vi.fn(
      async () => ({ ok: false, errors: ["company_read_only"] }) as NextStepResult,
    );
    show(steps(step({ must_answer: true })), { actions: { answer, openMessage: null } });
    await screen.findByRole("dialog");
    press("Not now");
    expect((await screen.findByRole("alert")).textContent).toContain("read-only");
    press("Answer later");
    expect(dialog()).toBeNull();
  });

  it("but holds them while only their own words are missing", async () => {
    const answer = vi.fn(async () => ({ ok: false, errors: ["day_invalid"] }) as NextStepResult);
    show(steps(step({ must_answer: true })), { actions: { answer, openMessage: null } });
    await screen.findByRole("dialog");
    press("Not now");
    await screen.findByRole("alert");
    expect(screen.queryByRole("button", { name: "Answer later" })).toBeNull();
  });

  it("nor while an answer hangs on a slow network", async () => {
    vi.useFakeTimers({ shouldAdvanceTime: true });
    try {
      const answer = vi.fn(() => new Promise<NextStepResult>(() => {}));
      show(steps(step({ must_answer: true })), { actions: { answer, openMessage: null } });
      await screen.findByRole("dialog");
      press("Not now");
      await act(() => vi.advanceTimersByTimeAsync(3000));
      expect(screen.queryByRole("button", { name: "Answer later" })).toBeNull();
      await act(() => vi.advanceTimersByTimeAsync(6000));
      press("Answer later");
      expect(dialog()).toBeNull();
    } finally {
      vi.useRealTimers();
    }
  });

  it("leaves another suggestion open when a slow answer arrives after all", async () => {
    vi.useFakeTimers({ shouldAdvanceTime: true });
    try {
      let arrive: (r: NextStepResult) => void = () => undefined;
      const answer = vi.fn(() => new Promise<NextStepResult>((r) => (arrive = r)));
      show(steps(step(), step({ rule_id: RULE_2, text: "Ask for a rating", action: "none" })), {
        actions: { answer, openMessage: null },
      });
      await screen.findByRole("dialog");
      press("Not now");
      await act(() => vi.advanceTimersByTimeAsync(9000));
      press("Answer later");
      press("Answer later");
      press("Answer: Ask for a rating");
      press("The customer said no");
      await act(async () => arrive({ ok: true }));
      expect(within(dialog()!).getByText("Ask for a rating")).toBeTruthy();
      expect(screen.getByLabelText(/Why/)).toBeTruthy();
      expect(screen.queryByText("Suggested now: Offer it every month")).toBeNull();
    } finally {
      vi.useRealTimers();
    }
  });

  it("never holds a person at the door, whoever they are in the office", async () => {
    for (const action of ["none", "add_follow_up_call"] as const) {
      const view = show(steps(step({ must_answer: true, action })), { variant: "phone" });
      await screen.findByRole("dialog");
      expect(screen.queryByText("An answer is needed here.")).toBeNull();
      press("Answer later");
      expect(dialog()).toBeNull();
      view.unmount();
      window.sessionStorage.clear();
    }
  });

  it("goes on to the next one when the first is closed, and keeps both on the page", async () => {
    show(
      steps(
        step({ can_act: false }),
        step({ rule_id: RULE_2, text: "Ask for a rating", action: "none", must_answer: true }),
      ),
    );
    await screen.findByRole("dialog");
    press("Leave it to the office");
    const second = await screen.findByRole("dialog");
    expect(within(second).getByText("Ask for a rating")).toBeTruthy();
    expect(within(second).getByText("An answer is needed here.")).toBeTruthy();
    expect(screen.getByText("Suggested now: Offer it every month")).toBeTruthy();
    expect(screen.getByText("Suggested now: Ask for a rating")).toBeTruthy();
    fireEvent.click(within(second).getByRole("button", { name: "Not now" }));
    await waitFor(() => expect(dialog()).toBeNull());
    press("Answer");
    expect(within(dialog()!).getByText("Offer it every month")).toBeTruthy();
  });

  it("leads to the recurring order form, filled in from this order", async () => {
    show(steps());
    const link = await screen.findByRole("link", { name: "Create recurring order" });
    expect(link.getAttribute("href")).toBe(`/recurring/new?job=${JOB}&step=${RULE}`);
  });

  it("leads to a new order in the other workspace by its name", async () => {
    show(
      steps(
        step({
          action: "new_first_entry",
          action_workspace_id: WORKSPACE_2,
          action_workspace_name: "Repairs",
        }),
      ),
    );
    const link = await screen.findByRole("link", { name: "New order in Repairs" });
    expect(link.getAttribute("href")).toBe(`/jobs/new?w=${WORKSPACE_2}&job=${JOB}&step=${RULE}`);
  });

  it("leaves to the office what this person can't do, but takes a no", async () => {
    show(steps(step({ can_act: false })));
    await screen.findByRole("dialog");
    expect(screen.queryByRole("link")).toBeNull();
    expect(screen.queryByRole("button", { name: "Not now" })).toBeNull();
    expect(screen.queryByRole("button", { name: "Already done" })).toBeNull();
    expect(screen.getByRole("button", { name: "The customer said no" })).toBeTruthy();
    press("Leave it to the office");
    expect(dialog()).toBeNull();
  });

  it("gives a field person no forms of the office, whatever they may do there", async () => {
    show(steps(step()), { variant: "phone" });
    await screen.findByRole("dialog");
    expect(screen.queryByRole("link")).toBeNull();
    expect(screen.getByRole("button", { name: "Leave it to the office" })).toBeTruthy();
  });

  it("makes the follow-up call on the day given", async () => {
    const { answer } = show(steps(step({ action: "add_follow_up_call" })));
    await screen.findByRole("dialog");
    press("Add a follow-up call");
    fireEvent.change(screen.getByLabelText(/Day of the call/), { target: { value: "2027-01-09" } });
    press("Save");
    expect(await screen.findByText("Choose a day from today, within a year.")).toBeTruthy();
    fireEvent.change(screen.getByLabelText(/Day of the call/), { target: { value: "2027-01-20" } });
    press("Save");
    await waitFor(() =>
      expect(args(answer)[2]).toMatchObject({ answer: "done", callOn: "2027-01-20" }),
    );
  });

  it("shows the message first, and counts it as done when WhatsApp is opened", async () => {
    const { answer, openMessage } = show(
      steps(step({ action: "send_template", template_id: TEMPLATE })),
    );
    await screen.findByRole("dialog");
    press("Prepare the message");
    expect(await screen.findByText("Shall we bring it every month?")).toBeTruthy();
    expect(args(openMessage)[0]).toEqual({ jobId: JOB, templateId: TEMPLATE });
    expect(answer).not.toHaveBeenCalled();
    fireEvent.click(screen.getByRole("link", { name: "Open WhatsApp" }));
    await waitFor(() => expect(args(answer)[2]).toMatchObject({ answer: "done" }));
  });

  it("asks one thing at a time", async () => {
    show(steps(step(), step({ rule_id: RULE_2, text: "Ask for a rating", action: "none" })));
    await screen.findByText("Offer it every month");
    expect(screen.queryByText("Ask for a rating")).toBeNull();
    press("Not now");
    expect(await screen.findByText("Ask for a rating")).toBeTruthy();
    expect(screen.queryByText("Offer it every month")).toBeNull();
  });

  it("says in words what was refused", async () => {
    show(steps(), {
      actions: {
        answer: vi.fn(async () => ({ ok: false, errors: ["not_there"] }) as NextStepResult),
        openMessage: null,
      },
    });
    await screen.findByRole("dialog");
    press("Not now");
    expect((await screen.findByRole("alert")).textContent).toContain("not there any more");
  });
});

describe("the Owner's rules", () => {
  const page = (more: Partial<RulesPage> = {}): RulesPage => ({
    rules: [rule(), rule({ id: RULE_2, name: "Old one", action: "none", is_active: false })],
    workspaces: [
      { id: WORKSPACE, name: "Deliveries", is_active: true, must_answer: false },
      { id: WORKSPACE_2, name: "Repairs", is_active: true, must_answer: true },
    ],
    templates: [{ id: TEMPLATE, name: "Monthly offer", workspace_id: WORKSPACE }],
    modules: { recurring: true, leads: true },
    ...more,
  });
  const show = (p = page()) => {
    const saveRule = vi.fn(async (): Promise<NextStepResult> => ({ ok: true }));
    const saveMustAnswer = vi.fn(async (): Promise<NextStepResult> => ({ ok: true }));
    return {
      saveRule,
      saveMustAnswer,
      ...render(<NextStepRulesScreen page={p} actions={{ saveRule, saveMustAnswer }} />),
    };
  };
  const place = (name: string) => screen.getByRole("region", { name });

  it("lists what each workspace suggests, and when", () => {
    const { container } = show();
    const here = within(place("Deliveries"));
    expect(here.getAllByText("Offer it every month")[0]).toBeTruthy();
    expect(here.getAllByText(/After an order is finished/)[0]).toBeTruthy();
    expect(here.getByRole("button", { name: "Switch on: Old one" })).toBeTruthy();
    expect(within(place("Repairs")).getByText("Nothing is suggested here yet.")).toBeTruthy();
    noTicks(container);
  });

  it("switches at once whether an answer is needed", async () => {
    const { saveMustAnswer } = show();
    fireEvent.click(within(place("Deliveries")).getByRole("switch"));
    await waitFor(() => expect(args(saveMustAnswer).slice(0, 2)).toEqual([WORKSPACE, true]));
  });

  it("adds a suggestion for the workspace it was opened in", async () => {
    const { saveRule } = show();
    fireEvent.click(within(place("Repairs")).getByRole("button", { name: "Add a suggestion" }));
    press("Save");
    expect(await screen.findByText("Write a name of 2 to 80 letters.")).toBeTruthy();
    fireEvent.change(screen.getByLabelText(/^Name/), { target: { value: "Yearly check" } });
    fireEvent.change(screen.getByLabelText(/What to suggest/), {
      target: { value: "Offer a yearly check" },
    });
    fireEvent.change(screen.getByLabelText(/^Button/), { target: { value: "new_first_entry" } });
    press("Save");
    expect(await screen.findByText("Choose the workspace of the new order.")).toBeTruthy();
    fireEvent.change(screen.getByLabelText(/In which workspace/), {
      target: { value: WORKSPACE },
    });
    press("Save");
    await waitFor(() =>
      expect(args(saveRule)[0]).toEqual({
        id: null,
        workspaceId: WORKSPACE_2,
        name: "Yearly check",
        shownAfter: "job_completed",
        text: "Offer a yearly check",
        action: "new_first_entry",
        actionWorkspaceId: WORKSPACE,
        actionTemplateId: "",
        onlyWithoutPlan: true,
        active: true,
      }),
    );
  });

  it("says why one that is on never comes up", () => {
    const base = page();
    show({
      ...base,
      rules: [
        rule({ name: "No feature" }),
        rule({ id: RULE_2, name: "No message", action: "send_template", action_template_id: JOB }),
        rule({
          id: JOB,
          name: "No place",
          action: "new_first_entry",
          action_workspace_id: WORKSPACE_2,
        }),
        rule({ id: TEMPLATE, name: "Works", action: "none" }),
      ],
      workspaces: base.workspaces.map((w) => ({ ...w, is_active: w.id === WORKSPACE })),
      modules: { recurring: false, leads: true },
    });
    const line = (name: string) => screen.getByText(name).closest("li")!.textContent;
    expect(line("No feature")).toContain("recurring orders are off");
    expect(line("No message")).toContain("its message is switched off");
    expect(line("No place")).toContain("its workspace is switched off");
    expect(line("Works")).not.toContain("Does not come up");
  });

  it("speaks of the suggestion, not of an answer, when it could not be saved", async () => {
    const { saveRule } = show();
    saveRule.mockResolvedValueOnce({ ok: false, errors: ["company_read_only"] });
    press("Switch off: Monthly offer");
    expect((await screen.findByRole("alert")).textContent).not.toContain("answer");
    saveRule.mockRejectedValueOnce(new Error("away"));
    press("Switch off: Monthly offer");
    await waitFor(() =>
      expect(screen.getByRole("alert").textContent).toContain("Nothing was saved"),
    );
    expect(screen.getByRole("alert").textContent).not.toContain("answer");
  });

  it("warns that a suggestion after a rating is read by people who don't see ratings", () => {
    show();
    fireEvent.click(within(place("Repairs")).getByRole("button", { name: "Add a suggestion" }));
    expect(screen.queryByText(/Don't mention the rating/)).toBeNull();
    fireEvent.change(screen.getByLabelText(/^When/), { target: { value: "rating_received" } });
    expect(screen.getByText(/Don't mention the rating/)).toBeTruthy();
  });

  it("switches one off and leaves the rest of it as it was", async () => {
    const { saveRule } = show();
    press("Switch off: Monthly offer");
    await waitFor(() =>
      expect(args(saveRule)[0]).toMatchObject({ id: RULE, name: "Monthly offer", active: false }),
    );
  });

  it("offers no message where the workspace has none", () => {
    show();
    fireEvent.click(within(place("Repairs")).getByRole("button", { name: "Add a suggestion" }));
    fireEvent.change(screen.getByLabelText(/^Button/), { target: { value: "send_template" } });
    expect(screen.getByText(/no message of its own yet/)).toBeTruthy();
  });
});

describe("who said no when asked", () => {
  const list = (more: Partial<DeclinedList> = {}): DeclinedList => ({
    total: 1,
    page: 1,
    page_size: 50,
    rows: [
      {
        id: "a1",
        customer_id: "c1",
        customer_name: "Example Person",
        mobile: "+919811100001",
        workspace_name: "Deliveries",
        branch_name: "Main",
        declined_reason: "price",
        reason_text: null,
        call_back_on: "2027-02-01",
        at: "2027-01-10T05:00:00Z",
        by: "Desk Person",
      },
    ],
    ...more,
  });
  it("names the customer, why, and when to call back", () => {
    render(<DeclinedWhenAsked initial={list()} refresh={vi.fn()} />);
    expect(screen.getByRole("link", { name: "Example Person" }).getAttribute("href")).toBe(
      "/customers/c1",
    );
    expect(screen.getByText("Price")).toBeTruthy();
    expect(screen.getByText(/Call back on/)).toBeTruthy();
  });
  it("is not there when nobody did", () => {
    const { container } = render(
      <DeclinedWhenAsked initial={list({ total: 0, rows: [] })} refresh={vi.fn()} />,
    );
    expect(container.textContent).toBe("");
  });
  it("reads the list when its part of the page is opened later", async () => {
    const first = vi.fn(async () => list());
    render(<DeclinedWhenAsked refresh={first} />);
    expect(await screen.findByText("Example Person")).toBeTruthy();
    expect(first).toHaveBeenCalledWith({ branchId: "", workspaceId: "", search: "" }, 1);
  });
  it("says so when that first read fails", async () => {
    const read = vi.fn(async (): Promise<DeclinedList | null> => null);
    render(<DeclinedWhenAsked refresh={read} />);
    expect((await screen.findByRole("alert")).textContent).toContain("could not be read");
    read.mockResolvedValue(list());
    press("Try again");
    expect(await screen.findByText("Example Person")).toBeTruthy();
    expect(screen.queryByRole("alert")).toBeNull();
  });
  it("shows nobody under filters it could not read", async () => {
    const at = (search: string) => (
      <ListPlace.Provider value={{ branchId: "", workspaceId: "", search }}>
        <DeclinedWhenAsked initial={list()} refresh={vi.fn(async () => null)} />
      </ListPlace.Provider>
    );
    const view = render(at(""));
    view.rerender(at("Other"));
    await screen.findByRole("alert");
    expect(screen.queryByText("Example Person")).toBeNull();
  });
  it("follows the filters above it, and is away while a kind is chosen", async () => {
    const read = vi.fn(async () => list({ rows: [{ ...list().rows[0]!, customer_name: "Two" }] }));
    const at = (place: ListPlaceValue | null) => (
      <ListPlace.Provider value={place}>
        <DeclinedWhenAsked initial={list()} refresh={read} />
      </ListPlace.Provider>
    );
    const view = render(at({ branchId: "", workspaceId: "", search: "" }));
    expect(screen.getByText("Example Person")).toBeTruthy();
    view.rerender(at({ branchId: "", workspaceId: WORKSPACE, search: "" }));
    expect(await screen.findByText("Two")).toBeTruthy();
    expect(read).toHaveBeenCalledTimes(1);
    expect(read).toHaveBeenCalledWith({ branchId: "", workspaceId: WORKSPACE, search: "" }, 1);
    view.rerender(at(null));
    expect(view.container.textContent).toBe("");
  });
  it("turns the page", async () => {
    const more = vi.fn(async () => list({ total: 60, page: 2 }));
    render(<DeclinedWhenAsked initial={list({ total: 60 })} refresh={more} />);
    press("Next");
    await waitFor(() =>
      expect(more).toHaveBeenCalledWith({ branchId: "", workspaceId: "", search: "" }, 2),
    );
  });
});
