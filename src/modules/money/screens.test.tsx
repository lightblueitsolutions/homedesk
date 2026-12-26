import { describe, expect, it, vi } from "vitest";
import { act, fireEvent, render, screen, waitFor } from "@testing-library/react";
import { PaymentPanel, type PaymentPanelActions } from "./components/PaymentPanel";
import { FieldCashScreen } from "./components/FieldCashScreen";
import { ReceiveCashScreen } from "./components/ReceiveCashScreen";
import { BalanceDueScreen } from "./components/BalanceDueScreen";
import { DayCloseScreen } from "./components/DayCloseScreen";
import type { BalanceDue, DayClosePreview, JobPanel, MyCash } from "./model";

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
});

describe("desk: receive cash", () => {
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
});

describe("day-end close", () => {
  const preview: DayClosePreview = {
    branch_id: id(90),
    day: "2026-11-22",
    open_day: "2026-11-22",
    today: "2026-11-22",
    closed: null,
    checklist: {
      in_progress: [{ id: id(1), job_number: "LS-000001" }],
      out_with_staff: [
        { id: id(1), job_number: "LS-000001", person_name: "Field One" },
        { id: id(2), job_number: "PD-000007", person_name: "Field Two" },
      ],
      number_pending: [],
      field_cash: [{ name: "Field Two", amount: 50 }],
      driver_cash: [],
      corrections: [],
      expected_desk_cash: 1000,
    },
    recent_closes: [],
  };

  it("lists what is still open and asks for a reason only when the count differs", async () => {
    const close = vi.fn(async () => ok(null));
    render(
      <DayCloseScreen
        branches={[
          { id: id(90), name: "Main", can_receive: true, can_close: true, is_level2: true },
        ]}
        initialBranchId={id(90)}
        initial={preview}
        currency="INR"
        actions={{ load: vi.fn(async () => preview), close }}
      />,
    );
    // Sent out counts, not only started; each order is named with the person who has it (DL-5411).
    expect(screen.getByText("Orders still out with staff: 2")).toBeTruthy();
    expect(screen.getByRole("link", { name: "LS-000001" })).toBeTruthy();
    expect(screen.getByRole("link", { name: "PD-000007" }).parentElement!.textContent).toBe(
      "PD-000007 Field Two",
    );
    const counted = screen.getByLabelText(/Desk cash counted/);
    fireEvent.change(counted, { target: { value: "1000" } });
    expect(screen.queryByLabelText(/Reason for the difference/)).toBeNull();
    fireEvent.change(counted, { target: { value: "990" } });
    expect(screen.getByText("-₹10.00")).toBeTruthy();
    fireEvent.change(screen.getByLabelText(/Reason for the difference/), {
      target: { value: "Coin short" },
    });
    await act(async () => {
      fireEvent.click(screen.getByRole("button", { name: /Close 22 Nov 2026/ }));
    });
    expect(close).toHaveBeenCalledWith(
      expect.objectContaining({
        branchId: id(90),
        day: "2026-11-22",
        countedAmount: "990",
        differenceReason: "Coin short",
      }),
    );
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
  const show = (over: Partial<BalanceDue> = {}, load = vi.fn()) =>
    render(<BalanceDueScreen initial={{ ...data, ...over }} currency="INR" actions={{ load }} />);

  it("lists who still owes, why, and what is owed back, each opening its order", () => {
    show();
    expect(screen.getByRole("link", { name: "PD-000001" }).getAttribute("href")).toBe(
      `/jobs/${id(1)}`,
    );
    expect(screen.getByText(/Short of change.*Anu Demo/)).toBeTruthy();
    expect(screen.queryByText(/not paid in money/i)).toBeNull();
    expect(screen.getAllByText("₹200.00").length).toBeGreaterThan(0);
    expect(screen.getByRole("link", { name: "LS-000002" })).toBeTruthy();
  });
  it("keeps the location that was open, and says so, when another could not be opened", async () => {
    const branches = [...data.branches, { id: id(81), name: "North" }];
    show(
      { branches },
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
});
