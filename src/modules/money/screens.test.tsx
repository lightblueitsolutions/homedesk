import { describe, expect, it, vi } from "vitest";
import { act, fireEvent, render, screen, waitFor } from "@testing-library/react";
import { PaymentPanel } from "./components/PaymentPanel";
import type { PaymentPanelActions } from "./components/payment-actions";
import { FieldCashScreen } from "./components/FieldCashScreen";
import { ReceiveCashScreen } from "./components/ReceiveCashScreen";
import { BalanceDueScreen } from "./components/BalanceDueScreen";
import { DayCloseScreen } from "./components/DayCloseScreen";
import type {
  BalanceDue,
  BillToCheck,
  DayClosePreview,
  JobPanel,
  MoneyResult,
  MyCash,
} from "./model";

vi.mock("next/navigation", () => ({ useRouter: () => ({ push: vi.fn(), refresh: vi.fn() }) }));

const id = (n: number) => `00000000-0000-4000-8000-${String(n).padStart(12, "0")}`;
const ok = <T,>(data: T) => ({ ok: true as const, data });

const panel = (over: Partial<JobPanel> = {}): JobPanel => ({
  job_id: id(1),
  bill_id: id(1),
  is_trip: true,
  job_status: "open",
  totals: { invoice: 1000, delivery_fee: 50, grand_total: 1050, paid: 300, balance_due: 750 },
  jobs: [
    {
      id: id(1),
      job_number: "LS-000001",
      workspace_id: id(70),
      workspace_name: "Lab",
      is_cancelled: false,
      is_completed: false,
    },
    {
      id: id(2),
      job_number: "PD-000001",
      workspace_id: id(71),
      workspace_name: "Pharmacy",
      is_cancelled: false,
      is_completed: false,
    },
  ],
  invoice_rows: [
    {
      id: id(10),
      job_id: id(1),
      kind: "invoice",
      invoice_number: "INV-A1",
      amount: 1000,
      corrects_row_id: null,
      reason: null,
      created_at: "2026-11-22T10:00:00Z",
      created_by_name: "Reception",
      is_mine: false,
    },
  ],
  delivery_fee: { is_customer_paying: true, amount: 50, created_at: "2026-11-22T10:00:00Z" },
  payments: [
    {
      id: id(20),
      job_id: id(1),
      kind: "advance",
      mode_id: id(30),
      mode_name: "Cash",
      is_cash_like: true,
      amount: 200,
      signed_amount: 200,
      reference: null,
      collected_by_name: "Field Two",
      is_driver: false,
      is_desk: false,
      corrects_payment_id: null,
      reason: null,
      business_date: "2026-11-22",
      created_at: "2026-11-22T10:05:00Z",
      created_by_name: "Field Two",
    },
  ],
  modes: [
    { id: id(30), name: "Cash", is_cash_like: true, base_key: "cash" },
    { id: id(31), name: "UPI", is_cash_like: false, base_key: "upi" },
  ],
  collectors: [{ staff_id: id(40), name: "Field Two", is_me: false, on_job: true }],
  external_driver: null,
  me: { staff_id: id(41), on_job: false },
  can: {
    record: true,
    correct: false,
    final: true,
    advance: true,
    edit_number: true,
    override_driver_limit: false,
    bill: true,
    correct_own: false,
    refund: true,
    late_payment: false,
    fee: true,
  },
  short: null,
  money_back: 0,
  other_back: 0,
  driver_limit: null,
  ...over,
});

const panelActions = (over: Partial<PaymentPanelActions> = {}): PaymentPanelActions => ({
  addInvoiceRow: vi.fn(async () => ok(null)),
  correctInvoiceRow: vi.fn(async () => ok(null)),
  setInvoiceNumber: vi.fn(async () => ok(null)),
  markNoInvoice: vi.fn(async () => ok(null)),
  setDeliveryFee: vi.fn(async () => ok(null)),
  recordPayment: vi.fn(async () => ok(null)),
  correctPayment: vi.fn(async () => ok(null)),
  overrideDriverLimit: vi.fn(async () => ok(null)),
  ...over,
});

describe("a refund that is corrected (DL-6043)", () => {
  const refund = {
    ...panel().payments[0]!,
    id: id(21),
    kind: "refund" as const,
    amount: 200,
    signed_amount: -200,
  };
  const less = {
    ...refund,
    id: id(22),
    kind: "correction_plus" as const,
    amount: 50,
    signed_amount: 50,
    corrects_payment_id: id(21),
  };

  it("says what less and more mean, and names the line that was added", () => {
    render(
      <PaymentPanel
        panel={panel({
          payments: [panel().payments[0]!, refund, less],
          can: { ...panel().can, correct: true },
        })}
        currency="INR"
        actions={panelActions()}
      />,
    );
    expect(screen.getByText("Refund correction (less given back)")).toBeTruthy();
    expect(screen.queryByText("Correction (more)")).toBeNull();
    const buttons = screen.getAllByRole("button", { name: "Correct" });
    expect(buttons).toHaveLength(2);
    fireEvent.click(buttons[1]!);
    expect(screen.getByText(/Choose less if less was given back/)).toBeTruthy();
  });
});

describe("who may enter the bill (DL-5701, DL-5702)", () => {
  const show = (can: Partial<JobPanel["can"]>, over: Partial<JobPanel> = {}) =>
    render(
      <PaymentPanel
        panel={panel({ ...over, can: { ...panel().can, ...can } })}
        currency="INR"
        actions={panelActions()}
      />,
    );
  const own = [{ ...panel().invoice_rows[0]!, is_mine: true }];

  it("shows the driver the bill without any way to change it", () => {
    show({ bill: false, edit_number: false, fee: false });
    expect(screen.getByText("INV-A1")).toBeTruthy();
    for (const name of [/add invoice row/i, /no invoice/i, /delivery fee/i, /fix number/i])
      expect(screen.queryByRole("button", { name })).toBeNull();
    expect(screen.getByText(/office enters the bill/i)).toBeTruthy();
  });
  it("lets the person who did a service put right their own bill, not another's", () => {
    show({ correct_own: true });
    expect(screen.queryByRole("button", { name: /correct amount/i })).toBeNull();
    expect(screen.queryByRole("button", { name: /fix number/i })).toBeNull();
    show({ correct_own: true }, { invoice_rows: own });
    expect(screen.getByRole("button", { name: /correct amount/i })).toBeTruthy();
    expect(screen.getByRole("button", { name: /fix number/i })).toBeTruthy();
  });
  it("says why money is still due and lets the office take it later (DL-5704, DL-5705)", () => {
    show(
      { late_payment: true },
      {
        job_status: "completed",
        short: { amount: 750, reason: "Short of change", by: "Anu", at: "2026-11-22T10:00:00Z" },
      },
    );
    expect(screen.getByText(/750.* still due.*Short of change.*Anu/)).toBeTruthy();
    fireEvent.click(screen.getByRole("button", { name: /later payment/i }));
    expect(screen.getByRole("dialog")).toBeTruthy();
  });
  it("lets the office give money back on a cancelled order (DL-5706)", () => {
    const totals = { invoice: 0, delivery_fee: 0, grand_total: 0, paid: 300, balance_due: -300 };
    const jobs = panel().jobs.map((j) => ({ ...j, is_cancelled: true }));
    show({ bill: false, fee: false }, { job_status: "cancelled", totals, jobs, money_back: 300 });
    fireEvent.click(screen.getByRole("button", { name: /^refund$/i }));
    expect(screen.getByRole("dialog")).toBeTruthy();
    expect(screen.queryByRole("button", { name: /take advance/i })).toBeNull();
  });
  it("tells everyone else that the office gives money back (DL-5708)", () => {
    const totals = { invoice: 0, delivery_fee: 0, grand_total: 0, paid: 300, balance_due: -300 };
    show({ refund: false }, { totals, money_back: 300 });
    expect(screen.queryByRole("button", { name: /^refund$/i })).toBeNull();
    expect(screen.getByText(/₹300\.00.*office records it/i)).toBeTruthy();
  });
  it("never offers cash for what was not paid in money (DL-5708)", () => {
    const totals = {
      invoice: 250,
      delivery_fee: 0,
      grand_total: 250,
      paid: 400,
      balance_due: -150,
    };
    show({}, { totals, money_back: 50, other_back: 100 });
    expect(screen.getByText(/₹100\.00.*not paid in money/i)).toBeTruthy();
    fireEvent.click(screen.getByRole("button", { name: /^refund$/i }));
    expect(screen.getByRole<HTMLInputElement>("textbox", { name: /amount/i }).value).toBe("50");
  });
  it("does not say money is owed back when all of it was written off (DL-5708)", () => {
    const totals = {
      invoice: 50,
      delivery_fee: 0,
      grand_total: 50,
      paid: 100,
      balance_due: -50,
    };
    show({}, { totals, money_back: 0, other_back: 0 });
    expect(screen.queryByText("Owed back to the customer")).toBeNull();
    expect(screen.getByText("Written off, nothing goes back")).toBeTruthy();
    expect(screen.queryByRole("button", { name: /^refund$/i })).toBeNull();
  });
  it("offers no refund when none of it was money", () => {
    const totals = {
      invoice: 250,
      delivery_fee: 0,
      grand_total: 250,
      paid: 400,
      balance_due: -150,
    };
    show({}, { totals, money_back: 0, other_back: 150 });
    expect(screen.queryByRole("button", { name: /^refund$/i })).toBeNull();
    expect(screen.getByText(/₹150\.00.*not paid in money.*someone who may correct/i)).toBeTruthy();
  });
  it("leaves the delivery fee to whoever the database lets change it (DL-5701)", () => {
    show({ bill: true, fee: false });
    expect(screen.getByRole("button", { name: /add invoice row/i })).toBeTruthy();
    expect(screen.queryByRole("button", { name: /delivery fee/i })).toBeNull();
  });
  it("names each part of the bill for a screen reader", () => {
    show({});
    expect(screen.getByRole("region", { name: "Invoice rows" })).toBeTruthy();
    expect(screen.getByRole("region", { name: "Payments" })).toBeTruthy();
  });
});

describe("payment panel on the job sheet", () => {
  it("shows one bill for the whole trip: rows + fee, paid, balance due", () => {
    render(<PaymentPanel panel={panel()} currency="INR" actions={panelActions()} />);
    expect(screen.getByRole("heading", { name: "Trip bill and payments" })).toBeTruthy();
    expect(screen.getByText("₹1,050.00")).toBeTruthy();
    expect(screen.getByText("₹750.00")).toBeTruthy();
    expect(screen.getByText("INV-A1")).toBeTruthy();
    expect(screen.getByText(/Collected by Field Two/)).toBeTruthy();
  });

  it("takes the final payment for the balance, recorded by the person at the desk", async () => {
    const recordPayment = vi.fn(async () => ok(null));
    render(
      <PaymentPanel panel={panel()} currency="INR" actions={panelActions({ recordPayment })} />,
    );
    fireEvent.click(screen.getByRole("button", { name: "Take final payment" }));
    const amount = screen.getByLabelText(/Amount/) as HTMLInputElement;
    expect(amount.value).toBe("750");
    await act(async () => {
      fireEvent.click(screen.getByRole("button", { name: "Save payment" }));
    });
    expect(recordPayment).toHaveBeenCalledWith(
      expect.objectContaining({
        jobId: id(1),
        kind: "final",
        modeId: id(30),
        amount: "750",
        collectedByStaffId: null,
        collectedByDriverId: null,
      }),
    );
  });

  it("shows the database's refusal in plain words and keeps the form open", async () => {
    const recordPayment = vi.fn(async () => ({
      ok: false as const,
      errors: ["more_than_due" as const],
    }));
    render(
      <PaymentPanel panel={panel()} currency="INR" actions={panelActions({ recordPayment })} />,
    );
    fireEvent.click(screen.getByRole("button", { name: "Take advance" }));
    fireEvent.change(screen.getByLabelText(/Amount/), { target: { value: "5000" } });
    await act(async () => {
      fireEvent.click(screen.getByRole("button", { name: "Save payment" }));
    });
    expect(screen.getByRole("alert").textContent).toContain("more than the balance due");
    expect(screen.getByRole("button", { name: "Save payment" })).toBeTruthy();
  });

  it("holds the typed amount while no answer came, so a changed one is never taken as the first (DL-6225)", async () => {
    const recordPayment = vi.fn<(input: unknown) => Promise<ReturnType<typeof ok>>>(async () =>
      ok({ id: "p9" }),
    );
    recordPayment.mockRejectedValueOnce(new TypeError("Failed to fetch"));
    render(
      <PaymentPanel
        panel={panel()}
        currency="INR"
        actions={panelActions({ recordPayment: recordPayment as never })}
      />,
    );
    fireEvent.click(screen.getByRole("button", { name: "Take advance" }));
    fireEvent.change(screen.getByLabelText(/Amount/), { target: { value: "500" } });
    const save = () => screen.getByRole("button", { name: "Save payment" });
    await act(async () => {
      fireEvent.click(save());
    });
    expect(screen.getByRole("alert").textContent).toMatch(/No answer came back/);
    expect(screen.getByText(/stays as it is until an answer comes/)).toBeTruthy();
    expect(screen.getByLabelText(/Amount/).matches(":disabled")).toBe(true);
    // The same press again: the same amount and the same key, and the answer frees the form.
    await act(async () => {
      fireEvent.click(save());
    });
    expect(recordPayment).toHaveBeenCalledTimes(2);
    expect(recordPayment.mock.calls[1]![0]).toEqual(recordPayment.mock.calls[0]![0]);
    await waitFor(() => expect(screen.queryByRole("dialog")).toBeNull());
  });

  it("hides final and advance when only the assigned person may take them, and says why", () => {
    render(
      <PaymentPanel
        panel={panel({
          can: {
            record: true,
            correct: false,
            final: false,
            advance: false,
            edit_number: true,
            override_driver_limit: false,
            bill: true,
            fee: true,
            correct_own: false,
            refund: false,
            late_payment: false,
          },
        })}
        currency="INR"
        actions={panelActions()}
      />,
    );
    expect(screen.queryByRole("button", { name: "Take final payment" })).toBeNull();
    expect(screen.queryByRole("button", { name: "Take advance" })).toBeNull();
    expect(screen.getByText(/Only the person assigned/)).toBeTruthy();
  });

  it("offers corrections only to people with the correction permission", () => {
    const { rerender } = render(
      <PaymentPanel panel={panel()} currency="INR" actions={panelActions()} />,
    );
    expect(screen.queryByRole("button", { name: "Correct amount" })).toBeNull();
    rerender(
      <PaymentPanel
        panel={panel({
          can: {
            record: true,
            correct: true,
            final: true,
            advance: true,
            edit_number: true,
            override_driver_limit: false,
            bill: true,
            fee: true,
            correct_own: false,
            refund: false,
            late_payment: false,
          },
        })}
        currency="INR"
        actions={panelActions()}
      />,
    );
    expect(screen.getByRole("button", { name: "Correct amount" })).toBeTruthy();
    expect(screen.getByRole("button", { name: "Correct" })).toBeTruthy();
  });

  it("gives a cancelled order's advance back, and offers nothing else on it (DL-5414)", () => {
    const base = panel();
    const cancelled = {
      ...base,
      is_trip: false,
      job_status: "cancelled",
      jobs: [{ ...base.jobs[0]!, is_cancelled: true }],
      invoice_rows: [],
    } as JobPanel;
    const show = (paid: number) => (
      <PaymentPanel
        panel={{
          ...cancelled,
          totals: { invoice: 0, delivery_fee: 0, grand_total: 0, paid, balance_due: -paid },
          money_back: paid,
        }}
        currency="INR"
        actions={panelActions()}
      />
    );
    const view = render(show(200));
    expect(screen.getByText("Owed back to the customer")).toBeTruthy();
    expect(screen.getByRole("button", { name: "Refund" })).toBeTruthy();
    expect(screen.queryByRole("button", { name: /Take/ })).toBeNull();
    // Given back in full: nothing left to refund.
    view.rerender(show(0));
    expect(screen.queryByRole("button", { name: "Refund" })).toBeNull();
  });

  it("lets a branch manager allow a driver above the cash limit, with a reason", async () => {
    const overrideDriverLimit = vi.fn(async () => ok(null));
    render(
      <PaymentPanel
        panel={panel({
          can: {
            record: true,
            correct: false,
            final: true,
            advance: true,
            edit_number: true,
            override_driver_limit: true,
            bill: true,
            fee: true,
            correct_own: false,
            refund: false,
            late_payment: false,
          },
          driver_limit: {
            limit: 5000,
            drivers: [{ id: id(50), name: "Ravi", pending: 6200, is_over_limit: true }],
            overrides: [],
          },
        })}
        currency="INR"
        actions={panelActions({ overrideDriverLimit })}
      />,
    );
    expect(screen.getByText("External driver cash limit")).toBeTruthy();
    expect(screen.getByText(/Above the limit/)).toBeTruthy();
    fireEvent.click(screen.getByRole("button", { name: "Allow a driver above the limit" }));
    fireEvent.change(screen.getByLabelText(/Reason/), { target: { value: "Only driver free" } });
    await act(async () => {
      fireEvent.click(screen.getByRole("button", { name: "Allow driver" }));
    });
    expect(overrideDriverLimit).toHaveBeenCalledWith({
      jobId: id(1),
      driverId: id(50),
      reason: "Only driver free",
    });
  });

  it("does not offer the driver override to the desk", () => {
    render(<PaymentPanel panel={panel()} currency="INR" actions={panelActions()} />);
    expect(screen.queryByText("External driver cash limit")).toBeNull();
  });
});

const myCash = (over: Partial<MyCash> = {}): MyCash => ({
  day_closed: [],
  cash_in_hand: 450,
  overdue: 0,
  oldest_collected_at: "2026-11-22T08:00:00Z",
  overdue_after_hours: 12,
  held: [
    {
      payment_id: id(20),
      job_id: id(1),
      job_number: "LS-000001",
      amount: 450,
      kind: "final",
      collected_at: "2026-11-22T08:00:00Z",
      recorded_by: "Desk One",
    },
  ],
  waiting: null,
  recent: [],
  server_time: new Date().toISOString(),
  ...over,
});

describe("field cash in hand", () => {
  it("shows the cash held and how to hand it over when nothing is waiting", () => {
    render(
      <FieldCashScreen
        initial={myCash()}
        currency="INR"
        actions={{ refresh: vi.fn(async () => myCash()), confirm: vi.fn() }}
      />,
    );
    expect(screen.getAllByText("₹450.00").length).toBeGreaterThan(0);
    expect(screen.getByText(/go to the desk/i)).toBeTruthy();
    expect(screen.getByText("Recorded as collected by you by Desk One.")).toBeTruthy();
    expect(screen.queryByLabelText(/Type the code/)).toBeNull();
  });

  it("says what was still with the person when the day was closed (DL-5724)", () => {
    render(
      <FieldCashScreen
        initial={myCash({ day_closed: [{ branch: "South", day: "2026-11-22", amount: 450 }] })}
        currency="INR"
        actions={{ refresh: vi.fn(async () => myCash()), confirm: vi.fn() }}
      />,
    );
    expect(screen.getByText(/South closed 22 Nov 2026.*₹450\.00.*in total/)).toBeTruthy();
  });

  it("asks for the desk's code, one big action, and reports a wrong code", async () => {
    const waiting = {
      attempt_id: id(60),
      counted_amount: 400,
      expected_amount: 450,
      expires_at: new Date(Date.now() + 120_000).toISOString(),
      wrong_tries: 0,
      desk_name: "Reception",
      branch_name: "Main",
    };
    const confirm = vi.fn(async () => ok({ outcome: "wrong_code" as const, tries_left: 4 }));
    render(
      <FieldCashScreen
        initial={myCash({ waiting })}
        currency="INR"
        actions={{ refresh: vi.fn(async () => myCash({ waiting })), confirm }}
      />,
    );
    expect(screen.getByText(/Reception at the desk counted ₹400.00/)).toBeTruthy();
    expect(screen.getByText(/₹50.00 stays with you/)).toBeTruthy();
    const box = screen.getByLabelText("Type the code shown at the desk");
    const button = screen.getByRole("button", { name: /Confirm handover of ₹400.00/ });
    expect((button as HTMLButtonElement).disabled).toBe(true);
    fireEvent.change(box, { target: { value: "12a3456" } });
    expect((box as HTMLInputElement).value).toBe("123456");
    await act(async () => {
      fireEvent.click(button);
    });
    expect(confirm).toHaveBeenCalledWith({ attemptId: id(60), code: "123456" });
    expect(screen.getByRole("status").textContent).toContain("4 tries left");
  });

  it("says who gave how much to whom and when, once the code is right (DL-5928)", async () => {
    const waiting = {
      attempt_id: id(60),
      counted_amount: 400,
      expected_amount: 450,
      expires_at: new Date(Date.now() + 120_000).toISOString(),
      wrong_tries: 0,
      desk_name: "Reception",
      branch_name: "Main",
    };
    const confirm = vi.fn(async () =>
      ok({
        outcome: "confirmed" as const,
        handover_id: id(61),
        amount: 400,
        confirmed_at: "2026-12-26T09:10:00Z",
        from_name: "Field Two",
        to_name: "Desk One",
      }),
    );
    render(
      <FieldCashScreen
        initial={myCash({ waiting })}
        currency="INR"
        actions={{ refresh: vi.fn(async () => myCash()), confirm }}
      />,
    );
    fireEvent.change(screen.getByLabelText("Type the code shown at the desk"), {
      target: { value: "123456" },
    });
    await act(async () => {
      fireEvent.click(screen.getByRole("button", { name: /Confirm handover/ }));
    });
    const said = screen.getByRole("status").textContent ?? "";
    for (const part of ["₹400.00", "Field Two", "Desk One", "2:40 PM"])
      expect(said).toContain(part);
  });
});

describe("desk: receive cash", () => {
  const cashList = {
    staff: [
      {
        staff_id: id(40),
        name: "Field Two",
        cash_in_hand: 450,
        overdue: 0,
        oldest_collected_at: null,
      },
    ],
    drivers: [{ driver_id: id(45), name: "Auto Driver", pending: 300 }],
    server_time: new Date().toISOString(),
  };
  const desk = (over: Partial<Parameters<typeof ReceiveCashScreen>[0]["actions"]>) => (
    <ReceiveCashScreen
      branches={[
        { id: id(90), name: "Main", can_receive: true, can_close: true, is_level2: false },
      ]}
      initialBranchId={id(90)}
      initialList={cashList}
      currency="INR"
      actions={{
        list: vi.fn(async () => null),
        detail: vi.fn(async () => ({ cash_in_hand: 300, overdue: 0, held: [] })),
        start: vi.fn(),
        attempt: vi.fn(async () => null),
        cancel: vi.fn(),
        driver: vi.fn(),
        left: vi.fn(),
        ...over,
      }}
    />
  );
  const said = () => screen.getByRole("status").textContent ?? "";

  it("tells the desk the whole handover: amount, from, to and time (DL-5928)", async () => {
    vi.useFakeTimers({ shouldAdvanceTime: true });
    try {
      render(
        desk({
          start: vi.fn(async () =>
            ok({
              attempt_id: id(60),
              code: "482913",
              expires_at: new Date(Date.now() + 120_000).toISOString(),
              expected_amount: 450,
              counted_amount: 450,
            }),
          ),
          attempt: vi.fn(async () => ({
            attempt_id: id(60),
            status: "confirmed" as const,
            counted_amount: 450,
            expected_amount: 450,
            wrong_tries: 0,
            expires_at: new Date(Date.now() + 120_000).toISOString(),
            from_name: "Field Two",
            to_name: "Desk One",
            confirmed_at: "2026-12-26T09:10:00Z",
            handover_id: id(61),
            server_time: new Date().toISOString(),
          })),
        }),
      );
      fireEvent.click(screen.getByRole("button", { name: /Field Two/ }));
      await waitFor(() => expect(screen.getByText("Expected: ₹300.00")).toBeTruthy());
      await act(async () => {
        fireEvent.click(screen.getByRole("button", { name: "Show code" }));
      });
      await act(async () => {
        await vi.advanceTimersByTimeAsync(2100);
      });
      for (const part of ["₹450.00", "Field Two", "Desk One", "2:40 PM"])
        expect(said()).toContain(part);
    } finally {
      vi.useRealTimers();
    }
  });

  it("does the same for an outside driver, and keeps a plain line when a repeat has no time", async () => {
    let full = true;
    render(
      desk({
        list: vi.fn(async () => cashList),
        driver: vi.fn(async () =>
          ok(
            full
              ? { id: id(62), received_at: "2026-12-26T09:10:00Z", to_name: "Desk One" }
              : { id: id(62) },
          ),
        ),
      }),
    );
    const record = async () => {
      fireEvent.click(screen.getByRole("button", { name: /Auto Driver/ }));
      await waitFor(() => expect(screen.getByText("Expected: ₹300.00")).toBeTruthy());
      await act(async () => {
        fireEvent.click(screen.getByRole("button", { name: "Record cash received" }));
      });
    };
    await record();
    for (const part of ["₹300.00", "Auto Driver", "Desk One", "2:40 PM"])
      expect(said()).toContain(part);
    full = false;
    await record();
    expect(said()).toBe("₹300.00 received from Auto Driver.");
  });

  describe("somebody who left with cash (DL-6049)", () => {
    const left = (can: boolean) => ({
      ...cashList,
      staff: [{ ...cashList.staff[0]!, name: "Gone Person", has_left: true }],
      can_receive_left: can,
    });
    const deskWith = (list: ReturnType<typeof left>, take = vi.fn()) => (
      <ReceiveCashScreen
        {...desk({
          left: take,
          list: vi.fn(async () => list),
          detail: vi.fn(async () => ({ cash_in_hand: 450, overdue: 0, held: [] })),
        }).props}
        initialList={list}
      />
    );

    it("is received without a code, with a reason, and the page says what is still missing", async () => {
      const take = vi.fn(async () => ok({ id: id(63), left_in_hand: 50 }));
      render(deskWith(left(true), take));
      fireEvent.click(screen.getByRole("button", { name: /Gone Person/ }));
      await waitFor(() => expect(screen.getByText("Expected: ₹450.00")).toBeTruthy());
      expect(screen.queryByRole("button", { name: "Show code" })).toBeNull();
      const save = screen.getByRole("button", { name: "Record cash received" });
      expect((save as HTMLButtonElement).disabled).toBe(true);
      fireEvent.change(screen.getByLabelText(/Cash counted/), { target: { value: "400" } });
      expect(screen.getByText("₹50.00 stays open under their name.")).toBeTruthy();
      fireEvent.change(screen.getByLabelText(/Reason/), { target: { value: "Left suddenly" } });
      await act(async () => {
        fireEvent.click(save);
      });
      expect(take).toHaveBeenCalledWith(
        expect.objectContaining({
          fromStaffId: id(40),
          countedAmount: "400",
          reason: "Left suddenly",
        }),
      );
      expect(said()).toContain("without a code");
      expect(said()).toContain("₹50.00 stays open");
    });

    it("names who can do it to a person who may not", () => {
      render(deskWith(left(false)));
      const row = screen.getByRole("button", { name: /Gone Person/ }) as HTMLButtonElement;
      expect(row.disabled).toBe(true);
      expect(row.textContent).toContain("A Branch Manager or Super Admin can receive this");
    });
  });

  it("counts the cash, then shows the 6-digit code for the field person", async () => {
    const start = vi.fn(async () =>
      ok({
        attempt_id: id(60),
        code: "482913",
        expires_at: new Date(Date.now() + 120_000).toISOString(),
        expected_amount: 450,
        counted_amount: 450,
      }),
    );
    render(
      <ReceiveCashScreen
        branches={[
          { id: id(90), name: "Main", can_receive: true, can_close: true, is_level2: false },
        ]}
        initialBranchId={id(90)}
        initialList={{
          staff: [
            {
              staff_id: id(40),
              name: "Field Two",
              cash_in_hand: 450,
              overdue: 0,
              oldest_collected_at: null,
            },
          ],
          drivers: [],
          server_time: new Date().toISOString(),
        }}
        currency="INR"
        actions={{
          list: vi.fn(async () => null),
          detail: vi.fn(async () => ({ cash_in_hand: 450, overdue: 0, held: [] })),
          start,
          attempt: vi.fn(async () => null),
          cancel: vi.fn(),
          driver: vi.fn(),
          left: vi.fn(),
        }}
      />,
    );
    fireEvent.click(screen.getByRole("button", { name: /Field Two/ }));
    await waitFor(() => expect(screen.getByText("Expected: ₹450.00")).toBeTruthy());
    expect((screen.getByLabelText(/Cash counted/) as HTMLInputElement).value).toBe("450");
    await act(async () => {
      fireEvent.click(screen.getByRole("button", { name: "Show code" }));
    });
    expect(start).toHaveBeenCalledWith(
      expect.objectContaining({ branchId: id(90), fromStaffId: id(40), countedAmount: "450" }),
    );
    expect(screen.getByLabelText("Handover code").textContent).toBe("482 913");
  });

  it("stops asking about a code shortly after it ran out (DL-3623)", async () => {
    vi.useFakeTimers({ now: new Date("2026-12-26T06:00:00Z") });
    try {
      const attempt = vi.fn(async () => null);
      render(
        <ReceiveCashScreen
          branches={[
            { id: id(90), name: "Main", can_receive: true, can_close: true, is_level2: false },
          ]}
          initialBranchId={id(90)}
          initialList={{
            staff: [
              {
                staff_id: id(40),
                name: "Field Two",
                cash_in_hand: 450,
                overdue: 0,
                oldest_collected_at: null,
              },
            ],
            drivers: [],
            server_time: new Date().toISOString(),
          }}
          currency="INR"
          actions={{
            list: vi.fn(async () => null),
            detail: vi.fn(async () => ({ cash_in_hand: 450, overdue: 0, held: [] })),
            start: vi.fn(async () =>
              ok({
                attempt_id: id(50),
                code: "482913",
                expires_at: "2026-12-26T06:01:00Z",
                counted_amount: 450,
                expected_amount: 450,
                difference: 0,
              }),
            ),
            attempt,
            cancel: vi.fn(),
            driver: vi.fn(),
            left: vi.fn(),
          }}
        />,
      );
      await act(async () => {
        fireEvent.click(screen.getByRole("button", { name: /Field Two/ }));
      });
      await act(async () => {
        fireEvent.click(screen.getByRole("button", { name: "Show code" }));
      });
      await act(async () => vi.advanceTimersByTimeAsync(60_000));
      const whileShowing = attempt.mock.calls.length;
      expect(whileShowing).toBeGreaterThan(20);
      await act(async () => vi.advanceTimersByTimeAsync(15_000));
      const after = attempt.mock.calls.length;
      expect(after).toBeLessThanOrEqual(whileShowing + 7);
      await act(async () => vi.advanceTimersByTimeAsync(120_000));
      expect(attempt.mock.calls.length).toBe(after);
    } finally {
      vi.useRealTimers();
    }
  });
});

describe("day-end close", () => {
  const job = (n: number, number: string) => ({ id: id(n), job_number: number });
  const preview: DayClosePreview = {
    branch_id: id(90),
    day: "2026-11-22",
    open_day: "2026-11-22",
    today: "2026-11-22",
    closed: null,
    checklist: {
      figures: "f1",
      finished: [job(3, "PD-000003")],
      unfinished: [{ ...job(1, "LS-000001"), stage: "On the way" }],
      out_with_staff: [{ id: id(1), job_number: "LS-000001", person_name: "Field One" }],
      number_pending: [],
      billed: { invoices: 900, delivery_fees: 50 },
      received: [
        { mode_id: id(30), name: "Cash", amount: 600 },
        { mode_id: id(31), name: "UPI", amount: 300 },
      ],
      tips: 50,
      handed_over: 400,
      field_cash: [{ staff_id: id(6), name: "Field Two", amount: 50, overdue_amount: 20 }],
      driver_cash: [
        { driver_id: id(8), name: "Outside Driver", amount: 30, mobile: "+919000000001" },
      ],
      receivables: { count: 1, amount: 200 },
      give_back: [{ ...job(4, "PD-000004"), amount: 150, other: 40 }],
      corrections: [],
      expected_desk_cash: 1000,
    },
    recent_closes: [],
  };
  const show = (
    close = vi.fn(async (): Promise<MoneyResult<unknown>> => ok(null)),
    load = vi.fn(async () => preview),
    initial = preview,
  ) => {
    render(
      <DayCloseScreen
        branches={[
          { id: id(90), name: "Main", can_receive: true, can_close: true, is_level2: true },
          { id: id(91), name: "North", can_receive: true, can_close: true, is_level2: true },
        ]}
        initialBranchId={id(90)}
        initial={initial}
        currency="INR"
        actions={{ load, close }}
      />,
    );
    return { close, load };
  };
  const confirm = (name: RegExp) => fireEvent.click(screen.getByRole("switch", { name }));
  const confirmAll = () => screen.getAllByRole("switch").forEach((s) => fireEvent.click(s));
  const button = () => screen.getByRole<HTMLButtonElement>("button", { name: /Close 22 Nov 2026/ });
  const count = (value: string) =>
    fireEvent.change(screen.getByLabelText(/Desk cash counted/), { target: { value } });

  it("shows the day's groups with their figures and what is still open", () => {
    show();
    expect(screen.getByRole("link", { name: "LS-000001" })).toBeTruthy();
    expect(screen.getByText("Not finished at day end: 1")).toBeTruthy();
    expect(screen.getByText("₹900.00", { selector: ".money-line--strong *" })).toBeTruthy();
    expect(screen.getByText(/Field Two · ₹50.00/)).toBeTruthy();
    expect(screen.getByText(/₹20.00 overdue/)).toBeTruthy();
    expect(screen.getByText(/Outside Driver · ₹30.00/)).toBeTruthy();
    // An order that is out is named with the person who has it (DL-5411).
    expect(screen.getByRole("link", { name: "LS-000001" }).parentElement!.textContent).toBe(
      "LS-000001 Field One",
    );
    expect(screen.getByText(/PD-000004 · ₹150.00/)).toBeTruthy();
    expect(screen.getByText(/₹40.00 was not paid in money/)).toBeTruthy();
    expect(screen.getAllByRole("switch")).toHaveLength(7);
  });

  it("closes only when every group is confirmed or has a reason", async () => {
    const { close } = show();
    count("1000");
    expect(button().disabled).toBe(true);
    confirmAll();
    expect(button().disabled).toBe(false);
    confirm(/Received/);
    expect(button().disabled).toBe(true);
    fireEvent.click(screen.getByRole("button", { name: /Received: something differs/ }));
    expect(button().disabled).toBe(true);
    fireEvent.change(screen.getByLabelText(/What differs in Received/), {
      target: { value: "UPI list shows 200 less" },
    });
    expect(button().disabled).toBe(false);
    await act(async () => void fireEvent.click(button()));
    expect(close).toHaveBeenCalledWith(
      expect.objectContaining({
        branchId: id(90),
        day: "2026-11-22",
        countedAmount: "1000",
        differenceReason: null,
        figures: "f1",
        groups: expect.objectContaining({
          orders: { ok: true },
          received: { ok: false, reason: "UPI list shows 200 less" },
        }),
      }),
    );
  });

  it("asks for a reason only when the desk cash differs", async () => {
    const { close } = show();
    confirmAll();
    count("1000");
    expect(screen.queryByLabelText(/Reason for the difference/)).toBeNull();
    count("990");
    expect(screen.getByText("-₹10.00")).toBeTruthy();
    expect(button().disabled).toBe(true);
    fireEvent.change(screen.getByLabelText(/Reason for the difference/), {
      target: { value: "Coin short" },
    });
    await act(async () => void fireEvent.click(button()));
    expect(close).toHaveBeenCalledWith(
      expect.objectContaining({ countedAmount: "990", differenceReason: "Coin short" }),
    );
  });

  it("shows the new figures and asks again when they changed while the page was open", async () => {
    const newer = { ...preview, checklist: { ...preview.checklist, figures: "f2", tips: 85 } };
    show(
      vi.fn(async (): Promise<MoneyResult<unknown>> => ({
        ok: false,
        errors: ["figures_changed"],
      })),
      vi.fn(async () => newer),
    );
    confirmAll();
    count("1000");
    await act(async () => void fireEvent.click(button()));
    expect(screen.getByRole("alert").textContent).toMatch(/changed while this page was open/);
    expect(screen.getByText("₹85.00")).toBeTruthy();
    expect(button().disabled).toBe(true);
  });

  it("shows the orders that were out on a day closed before the groups existed", () => {
    show(undefined, undefined, {
      ...preview,
      closed: {
        at: "2026-11-22T15:00:00Z",
        by: "Cashier",
        expected: 1000,
        counted: 1000,
        difference: 0,
        reason: null,
        groups: {},
      },
      checklist: { out_with_staff: [{ ...job(7, "PD-000007"), person_name: "Field Two" }] },
    });
    expect(screen.getByText("Orders still out with staff: 1")).toBeTruthy();
    expect(screen.getByRole("link", { name: "PD-000007" })).toBeTruthy();
  });
  it("shows a closed day with what was confirmed and nothing to press", () => {
    show(undefined, undefined, {
      ...preview,
      closed: {
        at: "2026-11-22T15:00:00Z",
        by: "Cashier",
        expected: 1000,
        counted: 1000,
        difference: 0,
        reason: null,
        groups: { received: { ok: false, reason: "UPI list shows 200 less" } },
      },
    });
    expect(screen.getByText(/UPI list shows 200 less/)).toBeTruthy();
    expect(screen.queryAllByRole("switch")).toHaveLength(0);
  });

  it("does not show made-up zeros for a day closed before these groups were kept", () => {
    show(undefined, undefined, {
      ...preview,
      checklist: { number_pending: [], field_cash: [], driver_cash: [], corrections: [] },
      closed: {
        at: "2026-11-01T15:00:00Z",
        by: "Cashier",
        expected: 1000,
        counted: 1000,
        difference: 0,
        reason: null,
        groups: {},
      },
    });
    expect(screen.getAllByText("Not kept for this day.")).toHaveLength(6);
    expect(screen.queryByText("₹0.00", { selector: ".money-group *" })).toBeNull();
    expect(screen.getByText("Nobody is holding cash")).toBeTruthy();
  });

  it("says which day is being closed as a heading, and what of the bills is on cancelled orders", () => {
    show(undefined, undefined, {
      ...preview,
      checklist: {
        ...preview.checklist,
        billed: { invoices: 900, delivery_fees: 50, surcharges: 70, cancelled: 120 },
      },
    });
    expect(screen.getByRole("heading", { name: "Closing 22 Nov 2026" })).toBeTruthy();
    expect(screen.getByText("Urgent surcharges").parentElement?.textContent).toMatch(/70\.00/);
    expect(screen.getByText(/on orders cancelled later/i).parentElement?.textContent).toMatch(
      /120\.00/,
    );
  });

  it("cannot close or confirm while another location is opening", async () => {
    let finish: (value: DayClosePreview) => void = () => {};
    const load = vi.fn(() => new Promise<DayClosePreview>((r) => (finish = r)));
    const { close } = show(undefined, load as never);
    confirmAll();
    count("1000");
    expect(button().disabled).toBe(false);
    fireEvent.change(screen.getByRole("combobox"), { target: { value: id(91) } });
    expect(button().disabled).toBe(true);
    for (const s of screen.getAllByRole("switch"))
      expect((s as HTMLButtonElement).disabled).toBe(true);
    fireEvent.submit(button().closest("form")!);
    expect(close).not.toHaveBeenCalled();
    await act(async () => finish({ ...preview, branch_id: id(91) }));
    expect((screen.getAllByRole("switch")[0] as HTMLButtonElement).disabled).toBe(false);
  });

  it("keeps the location that was open, and says so, when another could not be opened", async () => {
    show(
      undefined,
      vi.fn(async () => null as never),
    );
    await act(
      async () =>
        void fireEvent.change(screen.getByRole("combobox"), { target: { value: id(91) } }),
    );
    expect((screen.getByRole("combobox") as HTMLSelectElement).value).toBe(id(90));
    expect(screen.getByRole("alert").textContent).toMatch(/did not work/i);
    expect(screen.getAllByRole("switch")).toHaveLength(7);
  });

  it("shows the closed day when someone else closed it first", async () => {
    const closed = {
      ...preview,
      closed: {
        at: "2026-11-22T15:00:00Z",
        by: "Another Cashier",
        expected: 1000,
        counted: 1000,
        difference: 0,
        reason: null,
        groups: {},
      },
    };
    show(
      vi.fn(async (): Promise<MoneyResult<unknown>> => ({ ok: false, errors: ["day_closed"] })),
      vi.fn(async () => closed),
    );
    confirmAll();
    count("1000");
    await act(async () => void fireEvent.click(button()));
    expect(screen.getByText(/Another Cashier/)).toBeTruthy();
    expect(screen.queryAllByRole("switch")).toHaveLength(0);
  });

  it("says that today is closed and never offers tomorrow (DL-5711)", async () => {
    const { load } = show(undefined, undefined, {
      ...preview,
      open_day: "2026-11-23",
      closed: {
        at: "2026-11-22T15:00:00Z",
        by: "Cashier",
        expected: 1000,
        counted: 1000,
        difference: 0,
        reason: null,
        groups: {},
      },
    });
    expect(screen.getByRole("heading", { name: "Today is closed" })).toBeTruthy();
    expect(screen.getByText("Money recorded now counts for 23 Nov 2026.")).toBeTruthy();
    expect(screen.queryByRole("button", { name: /^(Close|Go to) / })).toBeNull();
    const day = screen.getByLabelText<HTMLInputElement>(/^Day/);
    expect(day.max).toBe("2026-11-22");
    // Typed past the limit: a browser lets that through.
    await act(async () => void fireEvent.change(day, { target: { value: "2026-11-23" } }));
    expect(load).not.toHaveBeenCalled();
    expect(screen.getByRole("heading", { name: "Today is closed" })).toBeTruthy();
  });

  it("leads from an earlier closed day to the day that is still open", () => {
    show(undefined, undefined, {
      ...preview,
      day: "2026-11-20",
      closed: {
        at: "2026-11-20T15:00:00Z",
        by: "Cashier",
        expected: 1000,
        counted: 1000,
        difference: 0,
        reason: null,
        groups: {},
      },
    });
    expect(screen.getByRole("heading", { name: "20 Nov 2026 is closed" })).toBeTruthy();
    expect(screen.getByRole("button", { name: "Go to 22 Nov 2026" })).toBeTruthy();
  });
});

describe("Balance due (DL-5706)", () => {
  const data: BalanceDue = {
    branches: [{ id: id(80), name: "South" }],
    branch_id: id(80),
    due: [
      {
        job_id: id(1),
        job_number: "PD-000001",
        customer_name: "Asha Demo",
        balance: 200,
        reason: "Short of change",
        by: "Anu Demo",
        since: "2026-11-22T10:00:00Z",
      },
    ],
    give_back: [
      {
        job_id: id(2),
        job_number: "LS-000002",
        customer_name: null,
        amount: 100,
        other: 0,
        since: "2026-11-22T10:00:00Z",
      },
    ],
  };
  const show = (over: Partial<BalanceDue> = {}, toCheck: BillToCheck[] = [], load = vi.fn()) =>
    render(
      <BalanceDueScreen
        initial={{ ...data, ...over }}
        initialToCheck={toCheck}
        currency="INR"
        actions={{ load, seen: vi.fn(async () => ok(null)) }}
      />,
    );

  it("lists who still owes, why, and what is owed back, each opening its order", () => {
    show();
    expect(screen.getByRole("link", { name: "PD-000001" }).getAttribute("href")).toBe(
      `/jobs/${id(1)}`,
    );
    expect(screen.getByText(/Short of change.*Anu Demo/)).toBeTruthy();
    expect(screen.queryByText(/not paid in money/i)).toBeNull();
    expect(screen.getAllByText("₹200.00").length).toBeGreaterThan(0);
    expect(screen.getByRole("link", { name: "LS-000002" })).toBeTruthy();
    expect(screen.queryByText(/bills to check/i)).toBeNull();
  });
  it("keeps the location that was open, and says so, when another could not be opened", async () => {
    const branches = [...data.branches, { id: id(81), name: "North" }];
    show(
      { branches },
      [],
      vi.fn(async () => null),
    );
    await act(
      async () =>
        void fireEvent.change(screen.getByRole("combobox"), { target: { value: id(81) } }),
    );
    expect((screen.getByRole("combobox") as HTMLSelectElement).value).toBe(id(80));
    expect(screen.getByRole("alert").textContent).toMatch(/did not work/i);
    expect(screen.getByRole("link", { name: "PD-000001" })).toBeTruthy();
  });
  it("keeps what was never paid in money apart from money to give back (DL-5708)", () => {
    show({ give_back: [{ ...data.give_back[0]!, amount: 0, other: 100 }] });
    expect(screen.queryByText("To give back")).toBeNull();
    expect(screen.getByText(/₹100\.00 was not paid in money.*correct that payment/i)).toBeTruthy();
  });
  it("says so when nobody owes anything", () => {
    show({ due: [], give_back: [] });
    expect(screen.getByText(/nobody owes/i)).toBeTruthy();
  });
  it("shows Bills to check only when a photo differs (DL-5734)", () => {
    show({}, [
      {
        attachment_id: id(90),
        job_id: id(1),
        job_number: "PD-000003",
        bill_amount: 900,
        read_amount: 850,
        at: "2026-11-22T10:00:00Z",
      },
    ]);
    expect(screen.getByRole("heading", { name: /bills to check/i })).toBeTruthy();
    expect(
      screen.getByText(/read ₹850\.00 on the photo.*bill said ₹900\.00 when the photo was added/i),
    ).toBeTruthy();
  });
});
