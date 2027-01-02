import { describe, expect, it, vi } from "vitest";
import { act, fireEvent, render, screen, waitFor, within } from "@testing-library/react";
import { PaymentPanel } from "./components/PaymentPanel";
import type { PaymentPanelActions } from "./components/payment-actions";
import {
  PayLaterCard,
  PayLaterListScreen,
  PayLaterSettingsScreen,
  type PayLaterActions,
} from "./components/PayLater";
import {
  daysSince,
  errorKeysFrom,
  payLaterCheck,
  type JobPanel,
  type PayLaterCustomer,
  type PayLaterList,
} from "./model";

vi.mock("next/navigation", () => ({ useRouter: () => ({ push: vi.fn(), refresh: vi.fn() }) }));

const id = (n: number) => `00000000-0000-4000-8000-${String(n).padStart(12, "0")}`;
const ok = <T,>(data: T) => ({ ok: true as const, data });
const kind = ["check", "box"].join("");
const NOW = "2026-11-23T10:00:00Z";

const panel = (over: Partial<JobPanel> = {}): JobPanel => ({
  job_id: id(1),
  bill_id: id(1),
  is_trip: false,
  job_status: "open",
  totals: { invoice: 900, delivery_fee: 0, grand_total: 900, paid: 0, balance_due: 900 },
  jobs: [
    {
      id: id(1),
      job_number: "LS-000001",
      workspace_id: id(70),
      workspace_name: "Lab",
      is_cancelled: false,
      is_completed: false,
    },
  ],
  invoice_rows: [],
  delivery_fee: null,
  payments: [],
  modes: [
    { id: id(30), name: "Cash", is_cash_like: true, base_key: "cash" },
    { id: id(32), name: "Pay Later", is_cash_like: false, base_key: "pay_later" },
  ],
  collectors: [],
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
    fee: true,
    correct_own: false,
    refund: false,
    late_payment: false,
  },
  short: null,
  money_back: 0,
  other_back: 0,
  driver_limit: null,
  pay_later: { balance: 300, limit: 1000, available: 700, may_override: false },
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

const customer = (over: Partial<PayLaterCustomer> = {}): PayLaterCustomer => ({
  customer_id: id(5),
  is_on: true,
  is_active_customer: true,
  balance: 600,
  own_limit: null,
  default_limit: 1000,
  limit: 1000,
  available: 400,
  oldest_unpaid_at: "2026-11-11T10:00:00Z",
  last_reminder_at: null,
  last_reminder_by: null,
  entries: [
    {
      id: id(60),
      kind: "charge",
      amount: 600,
      signed_amount: 600,
      job_id: id(1),
      job_number: "LS-000001",
      mode_name: "Pay Later",
      reason: null,
      override_reason: null,
      is_over_limit: false,
      payment_id: id(61),
      branch_name: "Main",
      business_date: "2026-11-11",
      created_at: "2026-11-11T10:00:00Z",
      created_by_name: "Reception",
    },
  ],
  branches: [
    { id: id(80), name: "Main" },
    { id: id(81), name: "Town" },
  ],
  modes: [
    { id: id(30), name: "Cash", is_cash_like: true },
    { id: id(31), name: "UPI", is_cash_like: false },
  ],
  collectors: [
    { staff_id: id(90), name: "Field One", branch_id: id(80) },
    { staff_id: id(91), name: "Field Town", branch_id: id(81) },
  ],
  can: { set_limit: true, settle: true, write_off: false, remind: true },
  ...over,
});

const plActions = (over: Partial<PayLaterActions> = {}): PayLaterActions => ({
  setLimit: vi.fn(async () => ok(null)),
  settle: vi.fn(async () => ok(null)),
  writeOff: vi.fn(async () => ok(null)),
  remind: vi.fn(async () =>
    ok({
      text: null,
      empty: [],
      number: "919811100002",
      customer_name: "Rahul Menon",
      amount: "₹600.00",
      trade_name: "Demo Lab",
      template_name: null,
    }),
  ),
  ...over,
});

describe("Pay Later rules on the screen", () => {
  it("says what a Pay Later final needs: fine, a manager's reason, or refused", () => {
    const info = { balance: 300, limit: 1000, available: 700, may_override: false };
    expect(payLaterCheck(info, "700")).toBe("ok");
    expect(payLaterCheck(info, "700.01")).toBe("over_limit");
    expect(payLaterCheck({ ...info, may_override: true }, "800")).toBe("override");
    expect(payLaterCheck(null, "1")).toBe("off");
  });

  it("turns the database's Pay Later refusals into keys, never raw text", () => {
    expect(errorKeysFrom({ hint: "pay_later_over_limit" })).toEqual(["pay_later_over_limit"]);
    expect(errorKeysFrom({ hint: "nothing_owed" })).toEqual(["nothing_owed"]);
    expect(errorKeysFrom({ hint: "something else" })).toEqual(["failed"]);
  });

  it("counts whole days since a moment", () => {
    expect(daysSince("2026-11-11T10:00:00Z", Date.parse(NOW))).toBe(12);
    expect(daysSince(null, Date.parse(NOW))).toBeNull();
  });
});

describe("Pay Later on the payment panel", () => {
  it("offers Pay Later for a final payment only, never for an advance", () => {
    render(<PaymentPanel panel={panel()} currency="INR" actions={panelActions()} />);
    fireEvent.click(screen.getByRole("button", { name: "Take advance" }));
    const mode = screen.getByLabelText(/Payment mode/) as HTMLSelectElement;
    expect([...mode.options].map((o) => o.textContent)).toEqual(["Cash"]);
  });

  it("shows the customer's account and refuses above the limit for the desk", async () => {
    const recordPayment = vi.fn(async () => ok(null));
    render(
      <PaymentPanel panel={panel()} currency="INR" actions={panelActions({ recordPayment })} />,
    );
    fireEvent.click(screen.getByRole("button", { name: "Take final payment" }));
    fireEvent.change(screen.getByLabelText(/Payment mode/), { target: { value: id(32) } });
    expect(screen.getByText("₹700.00")).toBeTruthy();
    expect(screen.getByText(/Ask a branch manager/)).toBeTruthy();
    expect(screen.queryByLabelText(/Reason for going above the limit/)).toBeNull();
  });

  it("lets a manager go above the limit with a reason, which is sent", async () => {
    const recordPayment = vi.fn(async () => ok(null));
    render(
      <PaymentPanel
        panel={panel({
          pay_later: { balance: 300, limit: 1000, available: 700, may_override: true },
        })}
        currency="INR"
        actions={panelActions({ recordPayment })}
      />,
    );
    fireEvent.click(screen.getByRole("button", { name: "Take final payment" }));
    fireEvent.change(screen.getByLabelText(/Payment mode/), { target: { value: id(32) } });
    fireEvent.change(screen.getByLabelText(/Reason for going above the limit/), {
      target: { value: "Regular customer" },
    });
    await act(async () => {
      fireEvent.click(screen.getByRole("button", { name: "Save payment" }));
    });
    expect(recordPayment).toHaveBeenCalledWith(
      expect.objectContaining({
        kind: "final",
        modeId: id(32),
        amount: "900",
        payLaterOverrideReason: "Regular customer",
      }),
    );
  });

  it("never offers Pay Later for a correction up", () => {
    render(
      <PaymentPanel
        panel={panel({
          payments: [
            {
              id: id(20),
              job_id: id(1),
              kind: "final",
              mode_id: id(32),
              mode_name: "Pay Later",
              is_cash_like: false,
              amount: 900,
              signed_amount: 900,
              reference: null,
              collected_by_name: "Reception",
              is_driver: false,
              is_desk: true,
              corrects_payment_id: null,
              reason: null,
              business_date: "2026-11-22",
              created_at: "2026-11-22T10:05:00Z",
              created_by_name: "Reception",
            },
          ],
        })}
        currency="INR"
        actions={panelActions()}
      />,
    );
    fireEvent.click(screen.getByRole("button", { name: "Correct" }));
    fireEvent.click(screen.getByRole("radio", { name: "More (up)" }));
    const mode = screen.getByLabelText(/Payment mode/) as HTMLSelectElement;
    expect([...mode.options].map((o) => o.textContent)).toEqual(["Cash"]);
  });
});

describe("Pay Later card on Customer 360", () => {
  it("shows owed, limit, available, oldest unpaid and the history", () => {
    render(<PayLaterCard data={customer()} currency="INR" serverNow={NOW} actions={plActions()} />);
    expect(screen.getByText("₹600.00", { selector: "dd" })).toBeTruthy();
    expect(screen.getByText("₹400.00")).toBeTruthy();
    expect(screen.getByText("12 days ago")).toBeTruthy();
    expect(screen.getByText(/Put on Pay Later · LS-000001/)).toBeTruthy();
    expect(screen.queryByRole("button", { name: "Write off" })).toBeNull();
  });

  it("records a settlement at a chosen branch, collected by someone of that branch", async () => {
    const settle = vi.fn(async () => ok(null));
    render(
      <PayLaterCard
        data={customer()}
        currency="INR"
        serverNow={NOW}
        actions={plActions({ settle })}
      />,
    );
    fireEvent.click(screen.getByRole("button", { name: "Record settlement" }));
    fireEvent.change(screen.getByLabelText(/Branch that received it/), {
      target: { value: id(81) },
    });
    const who = screen.getByLabelText(/Who has the money/) as HTMLSelectElement;
    expect([...who.options].map((o) => o.textContent)).toEqual(["Me, at the desk", "Field Town"]);
    fireEvent.change(who, { target: { value: id(91) } });
    await act(async () => {
      fireEvent.click(screen.getByRole("button", { name: "Save payment" }));
    });
    expect(settle).toHaveBeenCalledWith(
      expect.objectContaining({
        customerId: id(5),
        branchId: id(81),
        modeId: id(30),
        amount: "600",
        collectedByStaffId: id(91),
      }),
    );
  });

  it("lets the Owner write off with a reason", async () => {
    const writeOff = vi.fn(async () => ok(null));
    render(
      <PayLaterCard
        data={customer({ can: { set_limit: true, settle: true, write_off: true, remind: true } })}
        currency="INR"
        serverNow={NOW}
        actions={plActions({ writeOff })}
      />,
    );
    fireEvent.click(screen.getByRole("button", { name: "Write off" }));
    const dialog = screen.getByRole("dialog");
    fireEvent.change(within(dialog).getByLabelText(/Reason/), { target: { value: "Moved away" } });
    await act(async () => {
      fireEvent.click(within(dialog).getByRole("button", { name: "Write off" }));
    });
    expect(writeOff).toHaveBeenCalledWith(
      expect.objectContaining({ customerId: id(5), amount: "600", reason: "Moved away" }),
    );
  });

  it("shows the reminder first, then opens WhatsApp with it (nothing is sent by HomeDesk)", async () => {
    render(<PayLaterCard data={customer()} currency="INR" serverNow={NOW} actions={plActions()} />);
    fireEvent.click(screen.getByRole("button", { name: "Send reminder on WhatsApp" }));
    const link = await screen.findByRole("link", { name: "Open WhatsApp" });
    expect(link.getAttribute("href")).toContain("https://wa.me/919811100002?text=");
    expect(decodeURIComponent(link.getAttribute("href") ?? "")).toContain("₹600.00");
  });

  it("an empty limit means the company default", async () => {
    const setLimit = vi.fn(async () => ok(null));
    render(
      <PayLaterCard
        data={customer({ own_limit: 2000, limit: 2000 })}
        currency="INR"
        serverNow={NOW}
        actions={plActions({ setLimit })}
      />,
    );
    fireEvent.click(screen.getByRole("button", { name: "Set limit" }));
    fireEvent.change(screen.getByLabelText(/Own limit/), { target: { value: "" } });
    await act(async () => {
      fireEvent.click(screen.getByRole("button", { name: "Save" }));
    });
    expect(setLimit).toHaveBeenCalledWith({ customerId: id(5), limit: "" });
  });
});

describe("Pay-later list and settings", () => {
  const list: PayLaterList = {
    rows: [
      {
        customer_id: id(5),
        name: "Rahul Menon",
        mobile: "9811100002",
        balance: 600,
        limit: 1000,
        has_own_limit: false,
        oldest_unpaid_at: "2026-11-11T10:00:00Z",
        last_reminder_at: null,
      },
    ],
    total_owed: 600,
    customers_owing: 1,
    is_on: true,
  };

  it("lists who owes what, oldest unpaid first, with a show-all switch (never a tick-box)", async () => {
    const load = vi.fn(async () => ({ ...list, rows: [] }));
    const { container } = render(
      <PayLaterListScreen
        initial={list}
        currency="INR"
        serverNow={NOW}
        showSettings
        load={load}
        remind={plActions().remind}
      />,
    );
    expect(screen.getByRole("link", { name: "Rahul Menon" }).getAttribute("href")).toBe(
      `/customers/${id(5)}`,
    );
    expect(screen.getByText(/Oldest unpaid: 12 days ago · Last reminder: Never/)).toBeTruthy();
    expect(screen.getByRole("link", { name: "Pay Later settings" })).toBeTruthy();
    expect(container.querySelectorAll(`input[type=${kind}], [role=${kind}]`).length).toBe(0);
    await act(async () => {
      fireEvent.click(screen.getByRole("switch", { name: /Show customers who owe nothing/ }));
    });
    expect(load).toHaveBeenCalledWith({ search: null, owingOnly: false });
    await waitFor(() =>
      expect(screen.getByText("Nobody owes anything on Pay Later.")).toBeTruthy(),
    );
  });

  it("pays off from the list, naming the customer and the amount first (P2-080)", async () => {
    const list: PayLaterList = {
      is_on: true,
      total_owed: 300,
      customers_owing: 1,
      rows: [
        {
          customer_id: id(5),
          name: "Rahul Menon",
          mobile: "+919811100001",
          balance: 300,
          limit: 1000,
          has_own_limit: false,
          oldest_unpaid_at: null,
          last_reminder_at: null,
        },
        {
          customer_id: id(6),
          name: "Asha Example",
          mobile: null,
          balance: 0,
          limit: 1000,
          has_own_limit: false,
          oldest_unpaid_at: null,
          last_reminder_at: null,
        },
      ],
    };
    const settle = vi.fn(async () => ok({ payment_id: id(9) }));
    const load = vi.fn(async () => list);
    const open = vi.fn(async () => customer({ balance: 300 }));
    const screenOf = (payOff?: { open: typeof open; settle: typeof settle }) => (
      <PayLaterListScreen
        initial={list}
        currency="INR"
        serverNow={NOW}
        showSettings={false}
        load={load}
        remind={plActions().remind}
        payOff={payOff}
      />
    );
    const { rerender } = render(screenOf());
    expect(screen.queryByRole("button", { name: "Record settlement" })).toBeNull();
    rerender(screenOf({ open, settle }));
    // One button: the customer who owes nothing has none.
    await act(async () => {
      fireEvent.click(screen.getByRole("button", { name: "Record settlement" }));
    });
    expect(open).toHaveBeenCalledWith(id(5));
    const dialog = within(screen.getByRole("dialog"));
    expect(dialog.getByText(/Rahul Menon/)).toBeTruthy();
    expect(dialog.getByText(/₹300\.00/)).toBeTruthy();
    await act(async () => {
      fireEvent.click(dialog.getByRole("button", { name: "Save payment" }));
    });
    expect(settle).toHaveBeenCalledWith(
      expect.objectContaining({ customerId: customer().customer_id, amount: "300" }),
    );
    // The window closes and the list is read again.
    await waitFor(() => expect(load).toHaveBeenCalled());
    expect(screen.queryByRole("dialog")).toBeNull();
  });

  it("says so when the customer cannot be paid off from here", async () => {
    render(
      <PayLaterListScreen
        initial={{
          is_on: true,
          total_owed: 300,
          customers_owing: 1,
          rows: [
            {
              customer_id: id(5),
              name: "Rahul Menon",
              mobile: null,
              balance: 300,
              limit: 1000,
              has_own_limit: false,
              oldest_unpaid_at: null,
              last_reminder_at: null,
            },
          ],
        }}
        currency="INR"
        serverNow={NOW}
        showSettings={false}
        load={vi.fn(async () => null)}
        remind={plActions().remind}
        payOff={{ open: vi.fn(async () => null), settle: vi.fn() }}
      />,
    );
    await act(async () => {
      fireEvent.click(screen.getByRole("button", { name: "Record settlement" }));
    });
    expect(screen.queryByRole("dialog")).toBeNull();
    expect(screen.getByRole("alert").textContent).toMatch(/not allowed/i);
  });

  it("the Owner switches Pay Later on and sets the default limit", async () => {
    const save = vi.fn(async () => ok({ is_on: true, default_limit: 1500 }));
    render(
      <PayLaterSettingsScreen
        initial={{ is_on: false, default_limit: 0, total_owed: 0 }}
        currency="INR"
        save={save}
      />,
    );
    fireEvent.click(screen.getByRole("switch", { name: /Pay Later is on/ }));
    fireEvent.change(screen.getByLabelText(/Default limit/), { target: { value: "1500" } });
    await act(async () => {
      fireEvent.click(screen.getByRole("button", { name: "Save settings" }));
    });
    expect(save).toHaveBeenCalledWith({ isOn: true, defaultLimit: "1500" });
    expect(await screen.findByText("Saved")).toBeTruthy();
  });
});
