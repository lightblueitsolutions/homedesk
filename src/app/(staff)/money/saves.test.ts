import { describe, expect, it } from "vitest";
import {
  describeReads,
  describeSaves,
  id,
  KEY,
  replaceWorld,
  world,
} from "../../../../tests/unit/support/saves";

replaceWorld();
const m = await import("./actions");

const LONG = "x".repeat(301);

const payment = {
  jobId: id(1),
  modeId: id(2),
  kind: "final",
  amount: "1,250.50",
  reference: " UPI 7 ",
  reason: "",
  collectedByStaffId: id(3),
  collectedByDriverId: null,
  payLaterOverrideReason: null,
  requestKey: KEY,
};

describeSaves(
  "money saves",
  {
    addInvoiceRow: {
      run: m.addInvoiceRow,
      door: "money_action",
      action: "add_invoice_row",
      good: { jobId: id(1), invoiceNumber: " INV-7 ", amount: "1,000", requestKey: KEY },
      sends: {
        job_id: id(1),
        invoice_number: "INV-7",
        amount: "1000",
        reason: null,
        request_key: KEY,
      },
      refuses: [
        [null, "value_invalid"],
        [{ jobId: "1" }, "value_invalid"],
        [{ requestKey: undefined }, "value_invalid"],
        [{ reason: LONG }, "value_invalid"],
        [{ invoiceNumber: " " }, "invoice_number_required"],
        [{ amount: "0" }, "amount_invalid"],
        [{ amount: "-5" }, "amount_invalid"],
        [{ amount: 1000 }, "amount_invalid"],
      ],
    },
    correctInvoiceRow: {
      run: m.correctInvoiceRow,
      door: "money_action",
      action: "correct_invoice_row",
      good: {
        rowId: id(1),
        direction: "minus",
        amount: "40",
        reason: "Typed twice",
        requestKey: KEY,
      },
      sends: {
        row_id: id(1),
        direction: "minus",
        amount: "40",
        reason: "Typed twice",
        request_key: KEY,
      },
      refuses: [
        [[], "value_invalid"],
        [{ direction: "less" }, "value_invalid"],
        [{ reason: 5 }, "value_invalid"],
        [{ reason: "  " }, "reason_required"],
        [{ amount: "1.234" }, "amount_invalid"],
      ],
    },
    setInvoiceNumber: {
      run: m.setInvoiceNumber,
      door: "money_action",
      action: "set_invoice_number",
      good: { rowId: id(1), invoiceNumber: "INV-8", reason: null },
      sends: { row_id: id(1), invoice_number: "INV-8", reason: null },
      refuses: [
        [{ rowId: null }, "value_invalid"],
        [{ invoiceNumber: "9".repeat(61) }, "value_invalid"],
        [{ invoiceNumber: "" }, "invoice_number_required"],
      ],
    },
    markNoInvoice: {
      run: m.markNoInvoice,
      door: "money_action",
      action: "mark_no_invoice",
      good: { jobId: id(1), reason: "Free visit", requestKey: KEY },
      sends: { job_id: id(1), reason: "Free visit", request_key: KEY },
      refuses: [
        [{ jobId: 1 }, "value_invalid"],
        [{ reason: LONG }, "value_invalid"],
      ],
    },
    "setDeliveryFee, the customer pays": {
      run: m.setDeliveryFee,
      door: "money_action",
      action: "set_delivery_fee",
      good: { jobId: id(1), isCustomerPaying: true, amount: "60", requestKey: KEY },
      sends: {
        job_id: id(1),
        is_customer_paying: true,
        amount: "60",
        reason: null,
        request_key: KEY,
      },
      refuses: [
        [{ isCustomerPaying: "yes" }, "value_invalid"],
        [{ reason: LONG }, "value_invalid"],
        [{ amount: "" }, "amount_invalid"],
      ],
    },
    "setDeliveryFee, the company pays: a typed amount is dropped": {
      run: m.setDeliveryFee,
      door: "money_action",
      action: "set_delivery_fee",
      good: { jobId: id(1), isCustomerPaying: false, amount: "60", requestKey: KEY },
      sends: {
        job_id: id(1),
        is_customer_paying: false,
        amount: null,
        reason: null,
        request_key: KEY,
      },
      refuses: [[{ requestKey: "1" }, "value_invalid"]],
    },
    recordPayment: {
      run: m.recordPayment,
      door: "money_action",
      action: "record_payment",
      good: payment,
      sends: {
        job_id: id(1),
        kind: "final",
        payment_mode_id: id(2),
        amount: "1250.50",
        reference: "UPI 7",
        reason: null,
        collected_by_staff_id: id(3),
        collected_by_external_driver_id: null,
        pay_later_override_reason: null,
        request_key: KEY,
      },
      refuses: [
        [{ modeId: "cash" }, "value_invalid"],
        // Tips, corrections and settlements have their own saves.
        [{ kind: "tip" }, "value_invalid"],
        [{ kind: "correction_minus" }, "value_invalid"],
        [{ reference: "x".repeat(81) }, "value_invalid"],
        [{ amount: "1000000000000" }, "amount_invalid"],
        [{ collectedByStaffId: "me" }, "value_invalid"],
        [{ collectedByDriverId: 4 }, "value_invalid"],
        [{ payLaterOverrideReason: LONG }, "value_invalid"],
      ],
    },
    correctPayment: {
      run: m.correctPayment,
      door: "money_action",
      action: "correct_payment",
      good: {
        paymentId: id(1),
        direction: "plus",
        amount: "10",
        reason: "Counted again",
        requestKey: KEY,
      },
      sends: {
        payment_id: id(1),
        direction: "plus",
        payment_mode_id: null,
        amount: "10",
        reason: "Counted again",
        request_key: KEY,
      },
      refuses: [
        [{ paymentId: undefined }, "value_invalid"],
        [{ direction: "" }, "value_invalid"],
        [{ modeId: "cash" }, "value_invalid"],
        [{ reason: LONG }, "value_invalid"],
        [{ reason: null }, "reason_required"],
        [{ amount: "ten" }, "amount_invalid"],
      ],
    },
    startHandover: {
      run: m.startHandover,
      door: "money_action",
      action: "start_handover",
      good: { branchId: id(1), fromStaffId: id(2), countedAmount: "900", requestKey: KEY },
      sends: { branch_id: id(1), from_staff_id: id(2), counted_amount: "900", request_key: KEY },
      refuses: [
        [{ fromStaffId: "" }, "value_invalid"],
        [{ countedAmount: "0.00" }, "amount_invalid"],
      ],
    },
    confirmHandover: {
      run: m.confirmHandover,
      door: "money_action",
      action: "confirm_handover",
      good: { attemptId: id(1), code: "012345" },
      sends: { attempt_id: id(1), code: "012345" },
      refuses: [
        [{ code: "12345" }, "value_invalid"],
        [{ code: 123456 }, "value_invalid"],
        [{ code: "12345a" }, "value_invalid"],
        [{ attemptId: "x" }, "value_invalid"],
      ],
    },
    cancelHandover: {
      run: m.cancelHandover,
      door: "money_action",
      action: "cancel_handover",
      good: id(1),
      sends: { attempt_id: id(1) },
      refuses: [["x", "value_invalid"]],
    },
    recordDriverHandover: {
      run: m.recordDriverHandover,
      door: "money_action",
      action: "record_driver_handover",
      good: { branchId: id(1), driverId: id(2), amount: "75.5", requestKey: KEY },
      sends: { branch_id: id(1), external_driver_id: id(2), amount: "75.5", request_key: KEY },
      refuses: [
        [{ driverId: null }, "value_invalid"],
        [{ amount: "" }, "amount_invalid"],
      ],
    },
    receiveLeftStaff: {
      run: m.receiveLeftStaff,
      door: "money_action",
      action: "receive_left_staff",
      good: {
        branchId: id(1),
        fromStaffId: id(2),
        countedAmount: "900",
        reason: "Left the company",
        requestKey: KEY,
      },
      sends: {
        branch_id: id(1),
        from_staff_id: id(2),
        counted_amount: "900",
        reason: "Left the company",
        request_key: KEY,
      },
      refuses: [
        [{ fromStaffId: "" }, "value_invalid"],
        [{ countedAmount: "0" }, "amount_invalid"],
        [{ reason: LONG }, "value_invalid"],
        [{ reason: "" }, "reason_required"],
      ],
    },
    reverseHandover: {
      run: m.reverseHandover,
      door: "money_action",
      action: "reverse_handover",
      good: { handoverId: id(1), amount: "20", reason: "Wrong person", requestKey: KEY },
      sends: { handover_id: id(1), amount: "20", reason: "Wrong person", request_key: KEY },
      refuses: [
        [{ handoverId: 1 }, "value_invalid"],
        [{ reason: LONG }, "value_invalid"],
        [{ reason: "" }, "reason_required"],
        [{ amount: "x" }, "amount_invalid"],
      ],
    },
    "closeDay with nothing in the drawer": {
      run: m.closeDay,
      door: "money_action",
      action: "close_day",
      good: {
        branchId: id(1),
        day: "2026-12-20",
        countedAmount: "0.00",
        differenceReason: null,
        figures: "abc",
        groups: {
          received: { ok: true, reason: "not sent when right" },
          billed: { ok: false, reason: " One bill is missing " },
          unknown: { ok: true },
        },
        requestKey: KEY,
      },
      sends: {
        branch_id: id(1),
        business_date: "2026-12-20",
        counted_amount: "0",
        difference_reason: null,
        figures: "abc",
        groups: { received: { ok: true }, billed: { ok: false, reason: "One bill is missing" } },
        request_key: KEY,
      },
      refuses: [
        [{ day: "20-12-2026" }, "value_invalid"],
        [{ differenceReason: LONG }, "value_invalid"],
        [{ countedAmount: "" }, "amount_invalid"],
        [{ countedAmount: "-1" }, "amount_invalid"],
        [{ countedAmount: 5 }, "amount_invalid"],
        [{ groups: null }, "value_invalid"],
        [{ groups: { received: { ok: "yes" } } }, "value_invalid"],
        [{ groups: { received: { ok: false, reason: LONG } } }, "value_invalid"],
        [{ figures: 5 }, "value_invalid"],
      ],
    },
    overrideDriverLimit: {
      run: m.overrideDriverLimit,
      door: "money_action",
      action: "override_driver_limit",
      good: { jobId: id(1), driverId: id(2), reason: "Paid in this morning" },
      sends: { job_id: id(1), external_driver_id: id(2), reason: "Paid in this morning" },
      refuses: [
        [{ driverId: "x" }, "value_invalid"],
        [{ reason: LONG }, "value_invalid"],
        [{ reason: " " }, "reason_required"],
      ],
    },
    setPaymentChoice: {
      run: m.setPaymentChoice,
      door: "money_action",
      action: "set_payment_choice",
      good: { jobId: id(1), isAdvance: true },
      sends: { job_id: id(1), is_advance: true },
      refuses: [[{ isAdvance: 1 }, "value_invalid"]],
    },
    setPaymentChoices: {
      run: m.setPaymentChoices,
      door: "money_action",
      action: "set_payment_choice",
      good: { jobIds: [id(1), id(2)], isAdvance: false },
      sends: { job_ids: [id(1), id(2)], is_advance: false },
      refuses: [
        [{ jobIds: [] }, "value_invalid"],
        [{ jobIds: Array(11).fill(id(1)) }, "value_invalid"],
        [{ jobIds: [id(1), "x"] }, "value_invalid"],
        [{ isAdvance: null }, "value_invalid"],
      ],
    },
    saveDayCloseAlert: {
      run: m.saveDayCloseAlert,
      door: "money_action",
      action: "set_day_close_alert",
      good: "09:30",
      sends: { at: "09:30" },
      refuses: [
        ["25:00", "value_invalid"],
        [930, "value_invalid"],
      ],
    },
    "completeAndCollect, everything filled in": {
      run: m.completeAndCollect,
      door: "money_action",
      action: "complete_and_collect",
      good: {
        jobId: id(1),
        invoiceNumber: "INV-1",
        invoiceAmount: "500",
        payments: [{ modeId: id(2), amount: "450", reference: "R1", payLaterOverrideReason: "OK" }],
        proofNote: "Left at the door",
        shortReason: "Pays the rest tomorrow",
        collectedByStaffId: id(3),
        collectedByDriverId: id(4),
        expectedBalance: "500.00",
        requestKey: KEY,
      },
      sends: {
        job_id: id(1),
        invoice_number: "INV-1",
        invoice_amount: "500",
        payments: [
          {
            payment_mode_id: id(2),
            amount: "450",
            reference: "R1",
            pay_later_override_reason: "OK",
          },
        ],
        proof_note: "Left at the door",
        short_reason: "Pays the rest tomorrow",
        expected_balance: "500.00",
        collected_by_staff_id: id(3),
        collected_by_external_driver_id: id(4),
        request_key: KEY,
      },
      refuses: [
        [{ jobId: "x" }, "value_invalid"],
        [{ shortReason: LONG }, "value_invalid"],
        [{ invoiceAmount: "abc" }, "amount_invalid"],
        [{ invoiceNumber: "" }, "invoice_number_required"],
        [{ payments: null }, "value_invalid"],
        [{ payments: Array(7).fill({}) }, "value_invalid"],
        [{ payments: [{ modeId: "cash", amount: "5" }] }, "value_invalid"],
        [{ payments: [{ modeId: id(2), amount: "0" }] }, "amount_invalid"],
        [{ payments: [{ modeId: id(2), amount: "5", reference: 5 }] }, "value_invalid"],
        [{ collectedByStaffId: "x" }, "value_invalid"],
      ],
    },
    setPayLaterLimit: {
      run: m.setPayLaterLimit,
      door: "pay_later_action",
      action: "set_limit",
      good: { customerId: id(1), limit: "5,000" },
      sends: { customer_id: id(1), limit: "5000" },
      refuses: [
        [{ limit: 5000 }, "value_invalid"],
        [{ limit: "-1" }, "amount_invalid"],
      ],
    },
    recordSettlement: {
      run: m.recordSettlement,
      door: "pay_later_action",
      action: "record_settlement",
      good: { customerId: id(1), branchId: id(2), modeId: id(3), amount: "300", requestKey: KEY },
      sends: {
        customer_id: id(1),
        branch_id: id(2),
        payment_mode_id: id(3),
        amount: "300",
        reference: null,
        collected_by_staff_id: null,
        request_key: KEY,
      },
      refuses: [
        [{ branchId: null }, "value_invalid"],
        [{ collectedByStaffId: "x" }, "value_invalid"],
        [{ reference: 7 }, "value_invalid"],
        [{ amount: "0" }, "amount_invalid"],
      ],
    },
    writeOffPayLater: {
      run: m.writeOffPayLater,
      door: "pay_later_action",
      action: "write_off",
      good: { customerId: id(1), amount: "80", reason: "Moved away", requestKey: KEY },
      sends: { customer_id: id(1), amount: "80", reason: "Moved away", request_key: KEY },
      refuses: [
        [{ customerId: "x" }, "value_invalid"],
        [{ reason: LONG }, "value_invalid"],
        [{ reason: "" }, "reason_required"],
        [{ amount: "" }, "amount_invalid"],
      ],
    },
    openPayLaterReminder: {
      run: m.openPayLaterReminder,
      door: "pay_later_action",
      action: "open_reminder",
      good: id(1),
      sends: { customer_id: id(1) },
      refuses: [[null, "value_invalid"]],
    },
    savePayLaterSettings: {
      run: m.savePayLaterSettings,
      door: "pay_later_action",
      action: "save_settings",
      good: { isOn: true, defaultLimit: "2,000" },
      sends: { is_on: true, default_limit: "2000" },
      refuses: [
        [{ isOn: "on" }, "value_invalid"],
        [{ defaultLimit: "a" }, "amount_invalid"],
      ],
    },
  },
  false,
);

describe("money saves: limits and the Super Admin", () => {
  it("an empty Pay Later limit means the company's own, and 0 means none", async () => {
    await m.setPayLaterLimit({ customerId: id(1), limit: " " });
    await m.setPayLaterLimit({ customerId: id(1), limit: "0.00" });
    expect(world.door.mock.calls.map((c) => (c[1].p_args as { limit: string }).limit)).toEqual([
      "",
      "0",
    ]);
  });
  it("only the Super Admin sets the time of the day-end alert", async () => {
    world.me = { kind: "staff", isOwner: false };
    expect(await m.saveDayCloseAlert("09:30")).toEqual({ ok: false, errors: ["not_allowed"] });
    expect(world.door).not.toHaveBeenCalled();
  });
});

describeReads("money reads", {
  loadJobPanel: {
    run: m.loadJobPanel,
    fn: "money_job_panel",
    good: id(1),
    asks: { p_job_id: id(1) },
    refuses: ["x"],
  },
  loadMyCash: { run: m.loadMyCash, fn: "money_my_cash", good: undefined, asks: {}, refuses: [] },
  loadAttempt: {
    run: m.loadAttempt,
    fn: "money_attempt",
    good: id(1),
    asks: { p_attempt_id: id(1) },
    refuses: [null],
  },
  loadReceiveList: {
    run: m.loadReceiveList,
    fn: "money_receive_list",
    good: id(1),
    asks: { p_branch_id: id(1) },
    refuses: ["all"],
  },
  loadHolderDetail: {
    run: m.loadHolderDetail,
    fn: "money_holder_detail",
    good: { branchId: id(1), driverId: id(2) },
    asks: { p_branch_id: id(1), p_staff_id: null, p_driver_id: id(2) },
    // One holder: never none, never two.
    refuses: [null, { branchId: id(1) }, { branchId: id(1), staffId: id(2), driverId: id(3) }],
  },
  loadDeskStatement: {
    run: m.loadDeskStatement,
    fn: "money_desk_statement",
    good: { day: "2026-12-20" },
    asks: { p_day: "2026-12-20", p_staff_id: null },
    refuses: [null, { day: "today" }, { day: "2026-12-20", staffId: "me" }],
  },
  loadCashOverview: {
    run: m.loadCashOverview,
    fn: "money_cash_overview",
    good: null,
    asks: { p_branch_id: null },
    refuses: ["all"],
  },
  loadBillsToCheck: {
    run: m.loadBillsToCheck,
    fn: "money_bills_to_check",
    good: id(1),
    asks: { p_branch_id: id(1) },
    refuses: [null],
    nothing: [],
  },
  loadPayLaterCustomer: {
    run: m.loadPayLaterCustomer,
    fn: "pay_later_customer",
    good: id(1),
    asks: { p_customer_id: id(1) },
    refuses: [1],
  },
  loadPayLaterList: {
    run: m.loadPayLaterList,
    fn: "pay_later_list",
    good: { search: " 98 " },
    asks: { p_search: "98", p_owing_only: true },
    refuses: [{ search: 9 }, { owingOnly: "no" }],
  },
  loadJobPayment: {
    run: m.loadJobPayment,
    fn: "money_job_payment",
    good: id(1),
    asks: { p_job_id: id(1) },
    refuses: ["x"],
  },
});

describe("money reads: what needs more than one answer", () => {
  it("a signed-out person reads nothing", async () => {
    world.session = null;
    expect(await m.loadMyCash()).toBeNull();
    expect(await m.loadDayClose({ branchId: id(1) })).toBeNull();
    expect(world.own).not.toHaveBeenCalled();
  });
  it("balance due comes with the bills to check, and not without its list", async () => {
    world.own.mockImplementation(async (fn) => ({
      data: fn === "money_balance_due" ? { rows: [] } : [{ id: 1 }],
      error: null,
    }));
    expect(await m.loadBalanceDue(id(1))).toEqual({ list: { rows: [] }, toCheck: [{ id: 1 }] });
    world.own.mockResolvedValue({ data: null, error: { code: "42501" } });
    expect(await m.loadBalanceDue(id(1))).toBeNull();
    expect(await m.loadBalanceDue("all")).toBeNull();
  });
  it("the day-end close asks for the day it was given, or for the day to close", async () => {
    world.own.mockResolvedValue({ data: { business_date: "2026-12-20" }, error: null });
    await m.loadDayClose({ branchId: id(1), day: "2026-12-20" });
    expect(world.own).toHaveBeenCalledWith("money_day_close_preview", {
      p_branch_id: id(1),
      p_day: "2026-12-20",
    });
    world.own.mockClear();
    for (const bad of [null, { branchId: "x" }, { branchId: id(1), day: "yesterday" }])
      expect(await m.loadDayClose(bad)).toBeNull();
    expect(world.own).not.toHaveBeenCalled();
  });
});
