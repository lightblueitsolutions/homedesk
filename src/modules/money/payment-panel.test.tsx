import { describe, expect, it, vi } from "vitest";
import { act, cleanup, fireEvent, render, screen, waitFor, within } from "@testing-library/react";
import en from "@/locales/en/money.json";
import { PaymentPanel } from "./components/PaymentPanel";
import type { PaymentPanelActions } from "./components/payment-actions";
import { DeskStatementScreen } from "./components/DeskStatementScreen";
import type { DeskStatement, JobPanel, JobPayment, PanelPayment } from "./model";

vi.mock("next/navigation", () => ({ useRouter: () => ({ push: vi.fn(), refresh: vi.fn() }) }));

// What each window of the payment panel sends, what it refuses before sending, and that a refusal
// of the database keeps the window open with the reason in words.

const id = (n: number) => `00000000-0000-4000-8000-${String(n).padStart(12, "0")}`;
const ok = <T,>(data: T) => ({ ok: true as const, data });
// The database always answers with the row it wrote.
const saved = () => ok({ id: id(99) });
const refused = (key: string) =>
  vi.fn(async () => ({ ok: false as const, errors: [key] })) as never;

const job = (n: number, name: string, over: Partial<JobPanel["jobs"][number]> = {}) => ({
  id: id(n),
  job_number: `LS-00000${n}`,
  workspace_id: id(70 + n),
  workspace_name: name,
  is_cancelled: false,
  is_completed: false,
  ...over,
});
const row = {
  id: id(10),
  job_id: id(1),
  kind: "invoice" as const,
  invoice_number: "INV-A1",
  amount: 1000,
  corrects_row_id: null,
  reason: null,
  created_at: "2026-11-22T10:00:00Z",
  created_by_name: "Reception",
  is_mine: false,
};
const paid = (over: Partial<PanelPayment> = {}): PanelPayment => ({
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
  ...over,
});
const panel = (over: Partial<JobPanel> = {}, can: Partial<JobPanel["can"]> = {}): JobPanel => ({
  job_id: id(1),
  bill_id: id(1),
  is_trip: false,
  job_status: "open",
  totals: { invoice: 1000, delivery_fee: 0, grand_total: 1000, paid: 200, balance_due: 800 },
  jobs: [job(1, "Lab")],
  invoice_rows: [row],
  delivery_fee: null,
  payments: [paid()],
  modes: [
    { id: id(30), name: "Cash", is_cash_like: true, base_key: "cash" },
    { id: id(31), name: "UPI", is_cash_like: false, base_key: "upi" },
    { id: id(32), name: "Pay Later", is_cash_like: false, base_key: "pay_later" },
    { id: id(33), name: "Points", is_cash_like: false, base_key: "loyalty_points" },
  ],
  collectors: [{ staff_id: id(40), name: "Field Two", is_me: false, on_job: true }],
  external_driver: null,
  me: { staff_id: id(41), on_job: false },
  can: {
    record: true,
    correct: true,
    final: true,
    advance: true,
    edit_number: true,
    override_driver_limit: false,
    bill: true,
    correct_own: false,
    refund: true,
    late_payment: false,
    fee: true,
    ...can,
  },
  short: null,
  money_back: 0,
  other_back: 0,
  driver_limit: null,
  ...over,
});
const actions = (over: Partial<PaymentPanelActions> = {}): PaymentPanelActions => ({
  addInvoiceRow: vi.fn(async () => saved()),
  correctInvoiceRow: vi.fn(async () => saved()),
  setInvoiceNumber: vi.fn(async () => saved()),
  markNoInvoice: vi.fn(async () => saved()),
  setDeliveryFee: vi.fn(async () => saved()),
  recordPayment: vi.fn(async () => saved()),
  correctPayment: vi.fn(async () => saved()),
  overrideDriverLimit: vi.fn(async () => saved()),
  ...over,
});
const show = (
  p: JobPanel,
  a = actions(),
  rest: Partial<Parameters<typeof PaymentPanel>[0]> = {},
) => {
  render(<PaymentPanel panel={p} currency="INR" actions={a} {...rest} />);
  return a;
};
const press = async (name: string | RegExp) =>
  act(async () => {
    fireEvent.click(screen.getByRole("button", { name }));
  });
const type = (label: RegExp | string, value: string) =>
  fireEvent.change(within(screen.getByRole("dialog")).getByLabelText(label), { target: { value } });
const closed = () => waitFor(() => expect(screen.queryByRole("dialog")).toBeNull());

describe("adding an invoice row", () => {
  it("saves the number and amount on the job that was chosen, and closes", async () => {
    const a = show(panel({ is_trip: true, jobs: [job(1, "Lab"), job(2, "Pharmacy")] }));
    await press("Add invoice row");
    type("For job", id(2));
    type(/Invoice number/, "INV-B7");
    type(/Amount/, "450.50");
    await press("Save");
    expect(a.addInvoiceRow).toHaveBeenCalledWith({
      jobId: id(2),
      invoiceNumber: "INV-B7",
      amount: "450.50",
      reason: null,
      requestKey: expect.any(String),
    });
    await closed();
  });

  it("offers no cancelled job of the trip, so no bill lands on one", async () => {
    const jobs = [job(1, "Lab"), job(2, "Pharmacy", { is_cancelled: true }), job(3, "Home visit")];
    show(panel({ is_trip: true, jobs }));
    await press("Add invoice row");
    const names = within(screen.getByLabelText("For job"))
      .getAllByRole("option")
      .map((o) => o.textContent);
    expect(names).toEqual(["LS-000001 · Lab", "LS-000003 · Home visit"]);
  });

  it.each(["", "0", "12.345", "1.2.3"])("sends nothing for the amount %j", async (amount) => {
    const a = show(panel());
    await press("Add invoice row");
    type(/Invoice number/, "INV-B7");
    type(/Amount/, amount);
    await press("Save");
    expect(a.addInvoiceRow).not.toHaveBeenCalled();
    expect(screen.getByRole("dialog")).toBeTruthy();
  });

  it("asks for a reason once the job is completed, and sends it", async () => {
    const a = show(panel({ job_status: "completed" }));
    await press("Add invoice row");
    type(/Invoice number/, "INV-B7");
    type(/Amount/, "100");
    type(/Reason/, "Found later");
    await press("Save");
    expect(a.addInvoiceRow).toHaveBeenCalledWith(
      expect.objectContaining({ reason: "Found later" }),
    );
  });

  it("asks for no reason while the job is open", async () => {
    show(panel());
    await press("Add invoice row");
    expect(within(screen.getByRole("dialog")).queryByLabelText(/Reason/)).toBeNull();
  });

  it("stays open with the reason in words when the database refuses", async () => {
    show(panel(), actions({ addInvoiceRow: refused("edit_window_closed") }));
    await press("Add invoice row");
    type(/Invoice number/, "INV-B7");
    type(/Amount/, "100");
    await press("Save");
    expect(screen.getByRole("alert").textContent).toBe("This job can no longer be edited.");
    expect(screen.getByRole("dialog")).toBeTruthy();
  });
});

describe("no invoice for this job", () => {
  it("is offered only while nothing is billed", () => {
    show(panel());
    expect(screen.queryByRole("button", { name: "No invoice for this job" })).toBeNull();
  });

  it("sends the reason, and keeps the window when it is refused", async () => {
    const markNoInvoice = vi
      .fn()
      .mockResolvedValueOnce({ ok: false, errors: ["reason_required"] })
      .mockResolvedValue(saved());
    show(panel({ invoice_rows: [] }), actions({ markNoInvoice }));
    await press("No invoice for this job");
    await press("Mark as no invoice");
    expect(markNoInvoice.mock.calls[0]![0]).toMatchObject({ jobId: id(1), reason: null });
    expect(screen.getByRole("alert")).toBeTruthy();
    type(/Reason/, "Free check");
    await press("Mark as no invoice");
    expect(markNoInvoice.mock.calls[1]![0]).toMatchObject({ jobId: id(1), reason: "Free check" });
    await closed();
  });
});

describe("putting a bill row right", () => {
  it("changes the number only: no amount is asked for or sent", async () => {
    const a = show(panel());
    await press("Fix number");
    const dialog = screen.getByRole("dialog");
    expect(within(dialog).queryByLabelText(/Amount/)).toBeNull();
    expect(within(dialog).queryByLabelText(/Reason/)).toBeNull();
    type(/Invoice number/, "INV-A2");
    await press("Save");
    expect(a.setInvoiceNumber).toHaveBeenCalledWith({
      rowId: id(10),
      invoiceNumber: "INV-A2",
      reason: null,
    });
    await closed();
  });

  it("wants a reason for a new number once the job is completed", async () => {
    const a = show(panel({ job_status: "completed" }));
    await press("Fix number");
    type(/Invoice number/, "INV-A2");
    type(/Reason/, "Typing mistake");
    await press("Save");
    expect(a.setInvoiceNumber).toHaveBeenCalledWith(
      expect.objectContaining({ reason: "Typing mistake" }),
    );
  });

  it("adds a correction, down unless the person chooses up", async () => {
    const a = show(panel());
    await press("Correct amount");
    expect(screen.getByRole("radio", { name: "Less (down)" }).ariaChecked).toBe("true");
    expect(screen.getByText(/INV-A1 is ₹1,000\.00.*the original stays/)).toBeTruthy();
    fireEvent.click(screen.getByRole("radio", { name: "More (up)" }));
    type(/Amount/, "75");
    type(/Reason/, "One test more");
    await press("Save correction");
    expect(a.correctInvoiceRow).toHaveBeenCalledWith({
      rowId: id(10),
      direction: "plus",
      amount: "75",
      reason: "One test more",
      requestKey: expect.any(String),
    });
    await closed();
  });

  it("says why a correction was refused and keeps what was typed", async () => {
    show(panel(), actions({ correctInvoiceRow: refused("correction_too_large") }));
    await press("Correct amount");
    type(/Amount/, "5000");
    type(/Reason/, "Wrong bill");
    await press("Save correction");
    expect(screen.getByRole("alert").textContent).toMatch(/more than the amount it corrects/);
    expect(screen.getByLabelText<HTMLInputElement>(/Amount/).value).toBe("5000");
  });
});

describe("the delivery fee", () => {
  it("sends an amount when the customer pays, and none when it is free", async () => {
    const a = show(panel());
    await press("Set delivery fee");
    type(/Amount/, "50");
    await press("Save");
    expect(a.setDeliveryFee).toHaveBeenLastCalledWith(
      expect.objectContaining({ isCustomerPaying: true, amount: "50", reason: null }),
    );
    await closed();
    await press("Set delivery fee");
    type(/Amount/, "50");
    fireEvent.click(screen.getByRole("switch", { name: /Customer pays a delivery fee/ }));
    await press("Save");
    expect(a.setDeliveryFee).toHaveBeenLastCalledWith(
      expect.objectContaining({ isCustomerPaying: false, amount: null }),
    );
  });

  it("wants a reason when a fee that is set is changed", async () => {
    const fee = { is_customer_paying: true, amount: 50, created_at: "2026-11-22T10:00:00Z" };
    const a = show(panel({ delivery_fee: fee }));
    await press("Change delivery fee");
    expect(screen.getByLabelText<HTMLInputElement>(/Amount/).value).toBe("50");
    type(/Amount/, "80");
    type(/Reason/, "Longer way");
    await press("Save");
    expect(a.setDeliveryFee).toHaveBeenCalledWith(
      expect.objectContaining({ amount: "80", reason: "Longer way" }),
    );
  });

  it("stays off and locked while free delivery covers the bill", async () => {
    const a = show(panel(), actions(), { freeDelivery: true });
    await press("Set delivery fee");
    const paying = screen.getByRole<HTMLButtonElement>("switch", { name: /Customer pays/ });
    expect(paying.disabled).toBe(true);
    await press("Save");
    expect(a.setDeliveryFee).toHaveBeenCalledWith(
      expect.objectContaining({ isCustomerPaying: false, amount: null }),
    );
  });
});

describe("taking and giving money", () => {
  const choices = (label: RegExp) =>
    within(screen.getByLabelText(label))
      .getAllByRole("option")
      .map((o) => o.textContent);

  it("offers Pay Later for a final payment only, and points for none", async () => {
    show(panel());
    await press("Take final payment");
    expect(choices(/Payment mode/)).toEqual(["Cash", "UPI", "Pay Later"]);
    await press("Back");
    await press("Take advance");
    expect(choices(/Payment mode/)).toEqual(["Cash", "UPI"]);
  });

  it("records who has the money: the field person, or the external driver", async () => {
    const a = show(panel({ external_driver: { id: id(50), name: "Ravi" } }));
    await press("Take advance");
    type(/Amount/, "100");
    type(/Who has the money/, `s:${id(40)}`);
    type(/Reference/, "R-1");
    await press("Save payment");
    expect(a.recordPayment).toHaveBeenLastCalledWith(
      expect.objectContaining({
        kind: "advance",
        reference: "R-1",
        collectedByStaffId: id(40),
        collectedByDriverId: null,
      }),
    );
    await closed();
    await press("Take advance");
    type(/Amount/, "100");
    type(/Who has the money/, `d:${id(50)}`);
    await press("Save payment");
    expect(a.recordPayment).toHaveBeenLastCalledWith(
      expect.objectContaining({ collectedByStaffId: null, collectedByDriverId: id(50) }),
    );
  });

  it("gives back at most what was overpaid to start with, with its reason", async () => {
    const totals = {
      invoice: 100,
      delivery_fee: 0,
      grand_total: 100,
      paid: 200,
      balance_due: -100,
    };
    const a = show(panel({ totals, money_back: 100 }));
    await press("Refund");
    expect(screen.getByLabelText<HTMLInputElement>(/Amount/).value).toBe("100");
    type(/Reason/, "Test not done");
    await press("Save payment");
    expect(a.recordPayment).toHaveBeenCalledWith(
      expect.objectContaining({ kind: "refund", amount: "100", reason: "Test not done" }),
    );
  });

  it("corrects a payment down without asking for a mode, and up into a real one", async () => {
    const a = show(panel());
    await press("Correct");
    type(/Amount/, "20");
    type(/Reason/, "Counted again");
    expect(within(screen.getByRole("dialog")).queryByLabelText(/Payment mode/)).toBeNull();
    await press("Save correction");
    expect(a.correctPayment).toHaveBeenLastCalledWith(
      expect.objectContaining({ paymentId: id(20), direction: "minus", modeId: null }),
    );
    await closed();
    await press("Correct");
    fireEvent.click(screen.getByRole("radio", { name: "More (up)" }));
    expect(choices(/Payment mode/)).toEqual(["Cash", "UPI"]);
    type(/Payment mode/, id(31));
    type(/Amount/, "20");
    type(/Reason/, "Counted again");
    await press("Save correction");
    expect(a.correctPayment).toHaveBeenLastCalledWith(
      expect.objectContaining({ direction: "plus", modeId: id(31) }),
    );
  });

  it("never starts an upward correction of Pay Later in Pay Later", async () => {
    const a = show(panel({ payments: [paid({ mode_id: id(32), mode_name: "Pay Later" })] }));
    await press("Correct");
    fireEvent.click(screen.getByRole("radio", { name: "More (up)" }));
    type(/Amount/, "20");
    type(/Reason/, "Counted again");
    await press("Save correction");
    expect(a.correctPayment).toHaveBeenCalledWith(expect.objectContaining({ modeId: id(30) }));
  });

  it("offers no correction of a correction", () => {
    show(panel({ payments: [paid({ corrects_payment_id: id(19) })] }));
    expect(screen.queryByRole("button", { name: "Correct" })).toBeNull();
  });
});

describe("an external driver above the cash limit", () => {
  const driver_limit = {
    limit: 500,
    drivers: [
      { id: id(50), name: "Ravi", pending: 100, is_over_limit: false },
      { id: id(51), name: "Sunil", pending: 900, is_over_limit: true },
      { id: id(52), name: "Biju", pending: 700, is_over_limit: true },
    ],
    overrides: [{ driver_name: "Biju", by: "Anu", reason: "Late cash day", at: "2026-11-22" }],
  } as unknown as NonNullable<JobPanel["driver_limit"]>;

  it("starts on the first one above it, and sends the one that was chosen", async () => {
    const a = show(panel({ driver_limit }, { override_driver_limit: true }));
    expect(screen.getByText("Biju allowed by Anu: Late cash day")).toBeTruthy();
    await press("Allow a driver above the limit");
    expect(
      screen.getByRole<HTMLSelectElement>("combobox", { name: /^External driver/ }).value,
    ).toBe(id(51));
    fireEvent.change(screen.getByRole("combobox", { name: /^External driver/ }), {
      target: { value: id(52) },
    });
    type(/Reason/, "Hands over tonight");
    await press("Allow driver");
    expect(a.overrideDriverLimit).toHaveBeenCalledWith({
      jobId: id(1),
      driverId: id(52),
      reason: "Hands over tonight",
    });
  });
});

describe("what the panel tells a person who may not do it", () => {
  const overpaid = {
    totals: { invoice: 1000, delivery_fee: 0, grand_total: 1000, paid: 1050, balance_due: -50 },
    money_back: 50,
  };
  const byOffice = () => screen.queryByText(/₹50.* more than the bill.*the office records it/);
  const assigned = () => screen.queryByText(en.panel.finalAssignedOnly);

  it("names the money to give back only to one who records but may not give it back", () => {
    show(panel(overpaid, { refund: false }));
    expect(byOffice()).toBeTruthy();
    cleanup();
    show(panel(overpaid));
    expect(byOffice()).toBeNull();
    expect(screen.getByRole("button", { name: en.panel.refund })).toBeTruthy();
    cleanup();
    show(panel(overpaid, { refund: false, record: false }));
    expect(byOffice()).toBeNull();
  });

  it("explains a payment that is left to the assigned person, and nothing to one who may take all", () => {
    show(panel());
    expect(assigned()).toBeNull();
    cleanup();
    show(panel({}, { final: false }));
    expect(assigned()).toBeTruthy();
    expect(screen.queryByRole("button", { name: en.panel.takeFinal })).toBeNull();
    cleanup();
    show(panel({}, { final: false, record: false }));
    expect(assigned()).toBeNull();
  });
});

describe("how the order is paid", () => {
  const payment = {
    is_advance: false,
    can_choose: true,
    collect_stage: null,
  } as unknown as JobPayment;

  it("says the choice from first entry was lost until it is chosen here", async () => {
    const setPaymentChoice = vi.fn(async () => saved());
    show(panel(), actions({ setPaymentChoice }), { payment, choiceNotSaved: true });
    const lost = () => screen.queryAllByRole("alert").length;
    expect(lost()).toBe(1);
    await act(async () => {
      fireEvent.click(screen.getByRole("radio", { name: /Advance payment/ }));
    });
    expect(setPaymentChoice).toHaveBeenCalledWith({ jobId: id(1), isAdvance: true });
    await waitFor(() => expect(lost()).toBe(0));
  });

  it("keeps saying so when the choice is refused", async () => {
    const setPaymentChoice = refused("not_allowed");
    show(panel(), actions({ setPaymentChoice }), { payment, choiceNotSaved: true });
    await act(async () => {
      fireEvent.click(screen.getByRole("radio", { name: /Advance payment/ }));
    });
    expect(screen.getAllByRole("alert").map((e) => e.textContent)).toEqual([
      expect.stringMatching(/your payment choice was not/),
      "You are not allowed to do this.",
    ]);
  });

  it("says a lost advance only until one is recorded", () => {
    show(panel({ payments: [] }), actions(), { advanceNotSaved: true });
    expect(screen.getAllByRole("alert")).toHaveLength(1);
  });
  it("is silent about it once an advance is there", () => {
    show(panel(), actions(), { advanceNotSaved: true });
    expect(screen.queryByRole("alert")).toBeNull();
  });
});

describe("desk statement", () => {
  const statement = (over: Partial<DeskStatement> = {}): DeskStatement => ({
    staff_id: id(40),
    name: "Anu",
    day: "2026-11-22",
    received: [
      {
        id: id(60),
        kind: "staff",
        amount: 500,
        signed_amount: 500,
        from_name: "Field Two",
        is_driver_unverified: false,
        branch_name: "Main",
        reason: null,
        at: "2026-11-22T10:00:00Z",
      },
      {
        id: id(61),
        kind: "external_driver",
        amount: 200,
        signed_amount: 200,
        from_name: "Ravi",
        is_driver_unverified: true,
        branch_name: "Main",
        reason: null,
        at: "2026-11-22T11:00:00Z",
      },
      {
        id: id(62),
        kind: "reverse",
        amount: 100,
        signed_amount: -100,
        from_name: "Field Two",
        is_driver_unverified: false,
        branch_name: "Main",
        reason: "Counted twice",
        at: "2026-11-22T12:00:00Z",
      },
    ],
    collected: [
      { mode_id: id(30), mode_name: "Cash", is_cash_like: true, amount: 250, count: 2 },
      { mode_id: id(31), mode_name: "UPI", is_cash_like: false, amount: 900, count: 1 },
    ],
    staff_options: [
      { staff_id: id(40), name: "Anu" },
      { staff_id: id(41), name: "Binu" },
    ],
    ...over,
  });
  const open = (initial: DeskStatement | null, load = vi.fn(async () => initial)) => {
    render(
      <DeskStatementScreen
        initial={initial}
        day="2026-11-22"
        currency="INR"
        load={load as never}
      />,
    );
    return load as ReturnType<typeof vi.fn>;
  };
  const pick = (label: string, value: string) =>
    act(async () => {
      fireEvent.change(screen.getByLabelText(label), { target: { value } });
    });

  it("adds cash only to the cash total, with what was put back taken off", () => {
    open(statement());
    // 500 + 200 - 100 handed over, 250 taken in cash; the 900 by UPI is never cash.
    const values = [...document.querySelectorAll(".money-totals .money-line__value")].map(
      (e) => e.textContent,
    );
    expect(values).toEqual(["₹600.00", "₹250.00", "₹850.00", "₹900.00"]);
    expect(screen.getByText(/Counted twice/)).toBeTruthy();
  });

  it("shows nothing of anybody without the right", () => {
    open(null);
    expect(document.querySelector(".money-totals")).toBeNull();
    expect(screen.queryByLabelText("Desk user")).toBeNull();
  });

  it("offers other people only to those who may see them", () => {
    open(statement({ staff_options: null }));
    expect(screen.queryByLabelText("Desk user")).toBeNull();
  });

  it("asks again for the person or the day chosen, and not for half a date", async () => {
    const load = open(statement());
    await pick("Desk user", id(41));
    expect(load).toHaveBeenLastCalledWith({ day: "2026-11-22", staffId: id(41) });
    await pick("Day", "2026-11-21");
    expect(load).toHaveBeenLastCalledWith({ day: "2026-11-21", staffId: id(41) });
    await pick("Day", "");
    expect(load).toHaveBeenCalledTimes(2);
  });

  it("shows the last choice even when an earlier one answers after it", async () => {
    const waiting: Array<(s: DeskStatement | null) => void> = [];
    open(
      statement(),
      vi.fn(() => new Promise<DeskStatement | null>((r) => waiting.push(r))),
    );
    await pick("Desk user", id(41));
    await pick("Desk user", id(40));
    await act(async () => {
      waiting[1]!(statement({ collected: [], received: [] }));
    });
    await act(async () => {
      waiting[0]!(statement());
    });
    expect([...document.querySelectorAll(".money-totals .money-line__value")][3]!.textContent).toBe(
      "₹0.00",
    );
  });
});
