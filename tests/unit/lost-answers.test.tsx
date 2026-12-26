import { beforeEach, afterEach, describe, expect, it, vi } from "vitest";
import {
  act,
  cleanup,
  fireEvent,
  render,
  renderHook,
  screen,
  waitFor,
} from "@testing-library/react";
import { t } from "@/core/i18n";
import { takeKey } from "@/core/idempotency/keyed";
import { useChoice } from "@/core/ui/use-choice";
import { bookingErrorKey } from "@/modules/booking/model";
import { fieldErrorKey } from "@/modules/field/model";
import { locateErrorKey } from "@/modules/locate/model";
import { errorKeysFrom } from "@/modules/messaging/model";
import { smsOptionErrorKeys } from "@/modules/sms-options/model";
import { staffDocErrorKeys } from "@/modules/staff-documents/model";
import type { CashOverview, ReceiveList } from "@/modules/money/model";
import type { PayoutLine, PayoutsPage } from "@/modules/driver-pay/model";

// The screens that keep their own copy of what they show, when a save or a read gets no answer
// (DL-6225): nothing is entered twice, what was really recorded shows, and nobody is stuck.
const refresh = vi.fn();
const push = vi.fn();
vi.mock("next/navigation", () => ({
  useRouter: () => ({ refresh, push, replace: vi.fn() }),
  usePathname: () => "/settings/company",
}));
vi.mock("@/core/ui/ended-sign-in", () => ({ wentToSignIn: async () => false }));

const { PayoutsScreen } = await import("@/modules/driver-pay/components/PayoutsScreen");
const { CashOverviewScreen } = await import("@/modules/money/components/CashOverviewScreen");
const { ReceiveCashScreen } = await import("@/modules/money/components/ReceiveCashScreen");
const { TenantControls } = await import("@/modules/platform/ui/TenantControls");
const { SetupBar } = await import("@/modules/setup/ui/SetupBar");
const { refreshWhenReached } = await import("@/core/ui/refresh-when-reached");

const lost = () => Promise.reject(new Error("network"));
const press = (name: string | RegExp) =>
  act(async () => fireEvent.click(screen.getAllByRole("button", { name }).at(-1)!));
const type = (label: string | RegExp, value: string) =>
  fireEvent.change(screen.getByLabelText(label), { target: { value } });
const isHeld = (label: string | RegExp) => screen.getByLabelText(label).matches(":disabled");
const there = vi.fn(async (): Promise<Response> => new Response("{}"));

beforeEach(() => {
  refresh.mockClear();
  push.mockClear();
  there.mockReset().mockImplementation(async () => new Response("{}"));
  vi.stubGlobal("fetch", there);
});
afterEach(() => {
  cleanup();
  vi.useRealTimers();
  vi.unstubAllGlobals();
});

describe("a correction of a driver's paid line", () => {
  const line = {
    id: "p1",
    line_kind: "payout",
    status: "approved",
    branch_id: "b1",
    branch_name: "One",
    staff_id: "s1",
    driver_name: "Driver One",
    job_numbers: ["A-1"],
    calculated_amount: 80,
    payout_amount: 80,
    tip_amount: 0,
    delivery_fee: 0,
    parts: [],
    business_date: "2026-12-01",
    created_at: "2026-12-01T06:00:00Z",
    can_settle: true,
    can_correct: true,
  } as unknown as PayoutLine;
  const page: PayoutsPage = {
    can_settle: true,
    can_assign: false,
    branches: [{ id: "b1", name: "One" }],
    lines: [line],
  };
  const filters = { status: null, branchId: null, from: null, to: null };
  const show = (correct: ReturnType<typeof vi.fn>, load: ReturnType<typeof vi.fn>) =>
    render(
      <PayoutsScreen
        initial={page}
        initialFilters={filters}
        currency="INR"
        actions={{ load, approve: vi.fn(), settle: vi.fn(), override: vi.fn(), correct } as never}
      />,
    );
  const fill = async () => {
    await press(t("driverPay.payouts.correct"));
    type(/amount/i, "25");
    type(new RegExp(t("driverPay.common.reason")), "Longer way");
    await press(t("driverPay.common.save"));
  };

  it("cannot be changed after no answer came, and the same press again brings the answer", async () => {
    const correct = vi.fn().mockImplementationOnce(lost);
    correct.mockResolvedValueOnce({ ok: true, data: { id: "c1" } });
    show(correct, vi.fn().mockResolvedValue(page));
    await fill();
    expect(isHeld(/amount/i)).toBe(true);
    await press(t("driverPay.common.save"));
    expect(correct).toHaveBeenCalledTimes(2);
    expect(correct.mock.calls[1]![0]).toEqual(correct.mock.calls[0]![0]);
    await waitFor(() => expect(screen.queryByRole("dialog")).toBeNull());
  });

  it("closed without an answer: the lines are read again, and the next one is a new entry", async () => {
    const correct = vi.fn().mockImplementation(lost);
    const load = vi.fn().mockResolvedValue(page);
    show(correct, load);
    await fill();
    await press(t("driverPay.common.cancel"));
    await waitFor(() => expect(load).toHaveBeenCalledTimes(1));
    await fill();
    expect(correct.mock.calls[1]![0].requestKey).not.toBe(correct.mock.calls[0]![0].requestKey);
  });

  it("keeps the old lines under their own filters when a read gets no answer", async () => {
    show(vi.fn(), vi.fn().mockImplementation(lost));
    const status = screen.getAllByRole("combobox")[0] as HTMLSelectElement;
    const before = status.value;
    const other = [...status.options].find((o) => o.value !== before)!.value;
    await act(async () => fireEvent.change(status, { target: { value: other } }));
    expect(screen.getByText("Driver One")).toBeTruthy();
    await waitFor(() => expect(status.value).toBe(before));
  });
});

describe("a cash handover taken back", () => {
  it("closed without an answer: the overview shows what was really recorded", async () => {
    const handover = (reversed: number) => ({
      id: "h1",
      kind: "staff" as const,
      amount: 500,
      from_name: "Field One",
      to_name: "Desk",
      branch_name: "One",
      at: "2026-12-01T06:00:00Z",
      reversed,
      reason: null,
    });
    const data = (reversed: number): CashOverview => ({
      branches: [{ id: "b1", name: "One" }],
      staff: [],
      drivers: [],
      waiting: [],
      handovers: [handover(reversed)],
      server_time: "2026-12-01T06:00:00Z",
    });
    const load = vi.fn().mockResolvedValue(data(200));
    render(
      <CashOverviewScreen
        initial={data(0)}
        currency="INR"
        actions={{ load, reverse: vi.fn().mockImplementation(lost) }}
      />,
    );
    await press(t("money.overview.reverse"));
    type(/amount/i, "200");
    type(new RegExp(t("money.common.reason")), "Counted wrong");
    await press(t("money.overview.reverseSave"));
    expect(isHeld(/amount/i)).toBe(true);
    await press(t("money.common.back"));
    await waitFor(() => expect(load).toHaveBeenCalledTimes(1));
    await screen.findByText(/200\.00/);
  });
});

describe("a list, and the choice it was read with", () => {
  /** A read whose answers come when the test says so. */
  const later = () => {
    const open: Array<{ yes: (v: unknown) => void; no: () => void }> = [];
    const load = vi.fn(
      () => new Promise((yes, no) => open.push({ yes, no: () => no(new Error("network")) })),
    );
    return { load, open };
  };
  const start = () => renderHook(() => useChoice("a"));

  it("lands only the answer to the newest choice, and a late failure changes nothing", async () => {
    const { result } = start();
    const { load, open } = later();
    let first: unknown = "waiting";
    let second: unknown = "waiting";
    act(() => {
      void result.current.read("b", load).then((v) => (first = v));
      void result.current.read("c", load).then((v) => (second = v));
    });
    await act(async () => open[1]!.yes("rows of c"));
    await act(async () => open[0]!.no());
    expect([first, second]).toEqual([null, "rows of c"]);
    expect(result.current.choice).toBe("c");
    expect(result.current.now()).toBe("c");
  });

  it("goes back to the choice of what is shown, not to one that never came", async () => {
    const { result } = start();
    const { load, open } = later();
    act(() => {
      void result.current.read("b", load);
      void result.current.read("c", load);
    });
    await act(async () => open[0]!.no());
    expect(result.current.choice).toBe("c");
    // Refused, or not found: no error is thrown, and still the rows are not those of "c".
    await act(async () => open[1]!.yes(null));
    expect(result.current.choice).toBe("a");
    expect(result.current.now()).toBe("a");
  });

  it("reads again for the location that is chosen by then", async () => {
    there.mockImplementation(lost);
    const data: CashOverview = {
      branches: [
        { id: "b1", name: "One" },
        { id: "b2", name: "Two" },
      ],
      staff: [],
      drivers: [],
      waiting: [],
      handovers: [
        {
          id: "h1",
          kind: "staff",
          amount: 500,
          from_name: "Field One",
          to_name: "Desk",
          branch_name: "One",
          at: "2026-12-01T06:00:00Z",
          reversed: 0,
          reason: null,
        },
      ],
      server_time: "2026-12-01T06:00:00Z",
    };
    const load = vi.fn().mockResolvedValue(data);
    render(
      <CashOverviewScreen
        initial={data}
        currency="INR"
        actions={{ load, reverse: vi.fn().mockImplementation(lost) }}
      />,
    );
    await press(t("money.overview.reverse"));
    await press(t("money.overview.reverseSave"));
    await press(t("money.common.back"));
    const place = screen.getByRole("combobox") as HTMLSelectElement;
    await act(async () => fireEvent.change(place, { target: { value: "b2" } }));
    there.mockImplementation(async () => new Response("{}"));
    await act(async () => void window.dispatchEvent(new Event("online")));
    await waitFor(() => expect(load).toHaveBeenCalledTimes(2));
    expect(load.mock.calls.map((c) => c[0] as unknown)).toEqual(["b2", "b2"]);
    // A place that cannot be read does not stand above the figures of another.
    load.mockImplementationOnce(lost);
    await act(async () => fireEvent.change(place, { target: { value: "b1" } }));
    await waitFor(() => expect(place.value).toBe("b2"));
  });
});

describe("a link or a code that is shown once", () => {
  // The database does not say it a second time: the key is used, and the next press makes a new one.
  it("is told as such by every door that gives one", () => {
    const used = { hint: "request_key_used", code: "22023" };
    expect(locateErrorKey(used.hint)).toBe(used.hint);
    expect(fieldErrorKey(used.hint)).toBe(used.hint);
    expect(bookingErrorKey(used)).toBe(used.hint);
    expect(smsOptionErrorKeys(used).errors).toEqual([used.hint]);
    expect(errorKeysFrom(used)).toEqual([used.hint]);
    expect(staffDocErrorKeys(used)).toEqual([used.hint]);
    for (const part of ["locate", "field", "booking", "smsOptions", "messaging", "staffDocuments"])
      expect(t(`${part}.errors.request_key_used`)).toBe(t("core.errors.madeAlready"));
    expect(t("access.handover.errors.request_key_used")).toBe(t("core.errors.madeAlready"));
  });

  it("gives its key free, as every named reason does", () => {
    const send = () => takeKey("locate:new_link", { job_id: "j" });
    const first = send();
    first.answered({ status: 503, error: "failed" });
    expect(send().key).toBe(first.key);
    first.answered({ status: 400, error: "request_key_used" });
    const second = send();
    expect(second.key).not.toBe(first.key);
    second.answered({ status: 503, error: "email_failed" });
    expect(send().key).not.toBe(second.key);
  });
});

describe("receiving cash at the desk", () => {
  const list: ReceiveList = {
    staff: [
      {
        staff_id: "s1",
        name: "Field One",
        cash_in_hand: 500,
        overdue: 0,
        oldest_collected_at: null,
      },
    ],
    drivers: [],
    server_time: "2026-12-01T06:00:00Z",
  };
  const actions = () => ({
    list: vi.fn().mockResolvedValue(list),
    detail: vi.fn().mockResolvedValue({ cash_in_hand: 500, overdue: 0, held: [] }),
    start: vi.fn().mockResolvedValue({
      ok: true,
      data: {
        attempt_id: "a1",
        code: "4321",
        expires_at: new Date(Date.now() + 120_000).toISOString(),
        expected_amount: 500,
        counted_amount: 500,
      },
    }),
    attempt: vi.fn().mockResolvedValue(null),
    cancel: vi.fn(),
    driver: vi.fn(),
  });
  const show = (a: ReturnType<typeof actions>) =>
    render(
      <ReceiveCashScreen
        branches={[{ id: "b1", name: "One", can_receive: true } as never]}
        initialBranchId="b1"
        initialList={list}
        currency="INR"
        actions={a as never}
      />,
    );

  it("keeps the list when a look at it gets no answer", async () => {
    vi.useFakeTimers();
    const a = actions();
    a.list.mockImplementation(lost);
    show(a);
    await act(() => vi.advanceTimersByTimeAsync(16_000));
    expect(a.list).toHaveBeenCalled();
    expect(screen.getByText("Field One")).toBeTruthy();
  });

  it("offers another try and the way back when a person's cash could not be read", async () => {
    const a = actions();
    a.detail.mockImplementationOnce(lost);
    show(a);
    await press(/Field One/);
    expect(screen.getByRole("alert").textContent).toBe(t("core.errors.noAnswerRead"));
    expect(screen.getByRole("button", { name: t("money.common.back") })).toBeTruthy();
    await press(t("core.feel.retry"));
    await screen.findByRole("button", { name: t("money.receive.getCode") });
  });

  it("keeps the code on screen until its cancelling was heard", async () => {
    const a = actions();
    a.cancel.mockImplementationOnce(lost);
    a.cancel.mockResolvedValueOnce({ ok: true, data: { outcome: "cancelled" } });
    show(a);
    await press(/Field One/);
    await press(t("money.receive.getCode"));
    await waitFor(() => expect(document.body.textContent).toMatch(/4\s*3\s*2\s*1/));
    await press(t("money.receive.cancel"));
    expect(document.body.textContent).toMatch(/4\s*3\s*2\s*1/);
    await press(t("money.receive.cancel"));
    await screen.findByRole("button", { name: t("money.receive.getCode") });
  });
});

describe("a client's payment noted on the console", () => {
  it("is held after no clear answer, and starts over once the page was read again", async () => {
    const answers = [new Response("<html>", { status: 502 }), new Response("{}")];
    const sent: Array<Record<string, unknown>> = [];
    vi.stubGlobal(
      "fetch",
      vi.fn(async (url: string, init?: { body?: string }) => {
        if (init?.body) {
          sent.push(JSON.parse(init.body).values);
          return answers.shift()!;
        }
        return new Response("{}");
      }),
    );
    render(
      <TenantControls
        tenantId="t1"
        tenantName="Client"
        planKey={null}
        billingCycle="monthly"
        allowedBranches={1}
        paidUntil={null}
        status="active"
        hasAppointmentsAddon={false}
        removalScheduledAt={null}
        plans={[]}
        modules={[]}
        payments={[]}
      />,
    );
    const label = t("platform.controls.pay.amount");
    const amount = () => document.getElementById("ctl-pay-amount") as HTMLInputElement;
    expect(label).toBeTruthy();
    const pay = async () => {
      fireEvent.change(amount(), { target: { value: "900" } });
      await act(async () => fireEvent.submit(amount().form!));
    };
    await pay();
    await waitFor(() => expect(amount().matches(":disabled")).toBe(true));
    await press(t("platform.controls.startOver"));
    await waitFor(() => expect(refresh).toHaveBeenCalled());
    await waitFor(() => expect(amount().matches(":disabled")).toBe(false));
    expect(amount().value).toBe("");
    expect(screen.queryByRole("button", { name: t("platform.controls.startOver") })).toBeNull();
    await pay();
    expect(sent).toHaveLength(2);
    expect(sent[1]!.request_key).not.toBe(sent[0]!.request_key);
  });
});

describe("a client's payment taken back, and a start over that comes late", () => {
  const show = (payments: Array<{ id: string; label: string; reversible: boolean }>) => (
    <TenantControls
      tenantId="t1"
      tenantName="Client"
      planKey={null}
      billingCycle="monthly"
      allowedBranches={1}
      paidUntil={null}
      status="active"
      hasAppointmentsAddon={false}
      removalScheduledAt={null}
      plans={[]}
      modules={[]}
      payments={payments}
    />
  );
  const one = { id: "p1", label: "First", reversible: true };
  const two = { id: "p2", label: "Second", reversible: true };

  it("sends the payment that the list shows, also after it started over", async () => {
    const sent: Array<Record<string, unknown>> = [];
    let isLost = true;
    vi.stubGlobal(
      "fetch",
      vi.fn(async (_url: string, init?: { body?: string }) => {
        if (!init?.body) return new Response("{}");
        sent.push(JSON.parse(init.body).values);
        return new Response("{}", { status: isLost ? 503 : 200 });
      }),
    );
    const { rerender } = render(show([one, two]));
    const list = () => document.getElementById("ctl-rev") as HTMLSelectElement;
    const send = () => act(async () => fireEvent.submit(list().form!));
    await send();
    await waitFor(() => expect(list().matches(":disabled")).toBe(true));
    // The first was taken back after all: the page knows it, and the held form still means that one.
    rerender(show([two]));
    await send();
    expect(sent[1]).toEqual(sent[0]);
    await press(t("platform.controls.startOver"));
    await waitFor(() => expect(list().matches(":disabled")).toBe(false));
    expect(list().value).toBe("p2");
    isLost = false;
    await send();
    expect(sent[2]!.payment_id).toBe("p2");
    expect(sent[2]!.request_key).not.toBe(sent[0]!.request_key);
  });

  it("does not empty what was typed after the held one was saved", async () => {
    let isThere = false;
    let status = 503;
    vi.stubGlobal(
      "fetch",
      vi.fn(async (_url: string, init?: { body?: string }) => {
        if (init?.body) return new Response("{}", { status });
        if (!isThere) throw new Error("network");
        return new Response("{}");
      }),
    );
    render(show([]));
    const amount = () => document.getElementById("ctl-pay-amount") as HTMLInputElement;
    const type_ = (value: string) => fireEvent.change(amount(), { target: { value } });
    type_("900");
    await act(async () => fireEvent.submit(amount().form!));
    await press(t("platform.controls.startOver"));
    status = 200;
    await act(async () => fireEvent.submit(amount().form!));
    await waitFor(() => expect(amount().value).toBe(""));
    type_("100");
    isThere = true;
    await act(async () => void window.dispatchEvent(new Event("online")));
    await waitFor(() => expect(refresh).toHaveBeenCalledTimes(2));
    expect(amount().value).toBe("100");
  });
});

describe("a step of the set-up whose opening was refused", () => {
  it("is opened again before it is marked done", async () => {
    const mark = vi.fn(
      async (_step: string | null, action: string): Promise<{ ok: boolean; error?: string }> => {
        const opens = mark.mock.calls.filter((c) => c[1] === "open").length;
        if (action === "open")
          return opens > 1 ? { ok: true } : { ok: false, error: "unavailable" };
        return { ok: opens > 1 };
      },
    );
    render(
      <SetupBar state={{ done: [], skipped: [], finished: false } as never} mark={mark as never} />,
    );
    await press(t("setup.bar.done"));
    await waitFor(() => expect(push).toHaveBeenCalledWith("/setup"));
    expect(mark.mock.calls.map((c) => c[1])).toEqual(["open", "open", "done"]);
  });
});

describe("reading the page again when the connection is back", () => {
  it("does not give up after some minutes, and asks once more when it is back", async () => {
    vi.useFakeTimers();
    there.mockImplementation(lost);
    const read = vi.fn();
    refreshWhenReached(read);
    await vi.advanceTimersByTimeAsync(30 * 60_000);
    const asked = there.mock.calls.length;
    expect(asked).toBeGreaterThan(60);
    expect(asked, "less often after some minutes").toBeLessThan(120);
    expect(read).not.toHaveBeenCalled();
    there.mockImplementation(async () => new Response("{}"));
    window.dispatchEvent(new Event("online"));
    await vi.advanceTimersByTimeAsync(0);
    expect(read).toHaveBeenCalledTimes(1);
    await vi.advanceTimersByTimeAsync(10 * 60_000);
    expect(read).toHaveBeenCalledTimes(1);
  });
});
