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
const e = await import("./actions");
const d = await import("./driver-pay-actions");
const c = await import("./calculator/actions");

const LONG = "x".repeat(301);
const many = (n: number) => Array(n).fill(id(1));

describeSaves(
  "earnings saves",
  {
    saveRule: {
      run: e.saveRule,
      door: "earnings_action",
      action: "save_rule",
      good: { rule_id: id(1), rule_name: "Per job", workspace_ids: [id(2)] },
      sends: { rule_id: id(1), rule_name: "Per job", workspace_ids: [id(2)] },
      refuses: [
        [null, "value_invalid"],
        [{ rule_id: "x" }, "value_invalid"],
        [{ workspace_ids: ["x"] }, "value_invalid"],
        [{ branch_ids: many(201) }, "value_invalid"],
        [{ role_ids: "all" }, "value_invalid"],
      ],
    },
    setRuleActive: {
      run: e.setRuleActive,
      door: "earnings_action",
      action: "set_rule_active",
      good: { ruleId: id(1), isActive: false },
      sends: { rule_id: id(1), is_active: false },
      refuses: [[{ isActive: 0 }, "value_invalid"]],
    },
    approveLines: {
      run: e.approveLines,
      door: "earnings_action",
      action: "approve_lines",
      good: [id(1), id(2)],
      sends: { line_ids: [id(1), id(2)] },
      refuses: [
        [[], "lines_required"],
        [["x"], "lines_required"],
        [many(501), "lines_required"],
      ],
    },
    rejectLines: {
      run: e.rejectLines,
      door: "earnings_action",
      action: "reject_lines",
      good: { lineIds: [id(1)], reason: " Not done " },
      sends: { line_ids: [id(1)], reason: "Not done" },
      refuses: [
        [{ lineIds: [] }, "lines_required"],
        [{ reason: " " }, "reason_required"],
        [{ reason: LONG }, "reason_required"],
      ],
    },
    settleLines: {
      run: e.settleLines,
      door: "earnings_action",
      action: "settle_lines",
      good: { lineIds: [id(1)], note: "", total: 1250.5 },
      sends: { line_ids: [id(1)], note: null, total: "1250.50" },
      refuses: [
        [{ lineIds: null }, "lines_required"],
        [{ note: LONG }, "note_invalid"],
        // Without the total the person saw, nothing is settled.
        [{ total: undefined }, "value_invalid"],
        [{ total: "1250.50" }, "value_invalid"],
        [{ total: Infinity }, "value_invalid"],
      ],
    },
    continuePlan: {
      run: e.continuePlan,
      door: "earnings_action",
      action: "continue_plan",
      good: { planId: id(1), payTo: id(2), endsOn: "2027-03-31", reason: " Took over " },
      sends: {
        plan_id: id(1),
        pay_to_staff_id: id(2),
        ends_on: "2027-03-31",
        reason: "Took over",
      },
      refuses: [
        [{ planId: "x" }, "value_invalid"],
        [{ payTo: null }, "staff_invalid"],
        [{ endsOn: null }, "end_date_invalid"],
        [{ endsOn: "31 March" }, "end_date_invalid"],
        [{ reason: "" }, "reason_required"],
      ],
    },
    disputeLine: {
      run: e.disputeLine,
      door: "earnings_action",
      action: "dispute_line",
      good: { lineId: id(1), reason: " I was there too " },
      sends: { line_id: id(1), reason: "I was there too" },
      refuses: [
        [{ lineId: "x" }, "value_invalid"],
        [{ reason: " " }, "reason_required"],
        [{ reason: LONG }, "reason_required"],
      ],
    },
    "decideDispute, a new amount": {
      run: e.decideDispute,
      door: "earnings_action",
      action: "decide_dispute",
      good: { disputeId: id(1), decision: "change", note: "Half each", newAmount: "1,050.50" },
      sends: { dispute_id: id(1), decision: "change", note: "Half each", new_amount: "1050.50" },
      refuses: [
        [{ disputeId: "x" }, "value_invalid"],
        [{ decision: "maybe" }, "value_invalid"],
        [{ note: "" }, "note_required"],
        [{ newAmount: "" }, "amount_invalid"],
        [{ newAmount: "0" }, "amount_invalid"],
        [{ newAmount: 50 }, "amount_invalid"],
      ],
    },
    // An amount left in the box of a decision that changes nothing is not sent.
    "decideDispute, kept as it is": {
      run: e.decideDispute,
      door: "earnings_action",
      action: "decide_dispute",
      good: { disputeId: id(1), decision: "keep", note: "As agreed", newAmount: "99" },
      sends: { dispute_id: id(1), decision: "keep", note: "As agreed", new_amount: null },
      refuses: [[{ note: LONG }, "note_required"]],
    },
    correctLine: {
      run: e.correctLine,
      door: "earnings_action",
      action: "correct_line",
      good: { lineId: id(1), amount: " -50 ", reason: "Counted twice" },
      sends: { line_id: id(1), amount: "-50", reason: "Counted twice" },
      refuses: [
        [{ lineId: null }, "value_invalid"],
        [{ amount: "-0" }, "amount_invalid"],
        [{ amount: "--5" }, "amount_invalid"],
        [{ reason: "" }, "reason_required"],
      ],
    },
    correctTeam: {
      run: e.correctTeam,
      door: "earnings_action",
      action: "correct_team",
      good: { jobId: id(1), assigned: id(2), accompanying: [id(3)], lead: null, reason: "Swapped" },
      sends: {
        job_id: id(1),
        assigned_staff_id: id(2),
        accompanying_staff_ids: [id(3)],
        lead_worker_id: null,
        reason: "Swapped",
      },
      refuses: [
        [{ jobId: "x" }, "value_invalid"],
        [{ assigned: undefined }, "value_invalid"],
        [{ lead: "me" }, "value_invalid"],
        [{ accompanying: many(21) }, "value_invalid"],
        [{ reason: "x".repeat(201) }, "team_reason_required"],
      ],
    },
    setJobShares: {
      run: e.setJobShares,
      door: "earnings_action",
      action: "set_job_shares",
      good: {
        jobId: id(1),
        shares: [
          { staffId: id(2), percent: "60" },
          { staffId: id(3), percent: "40.0" },
        ],
      },
      sends: {
        job_id: id(1),
        shares: [
          { staff_id: id(2), share_percent: "60" },
          { staff_id: id(3), share_percent: "40.0" },
        ],
      },
      refuses: [
        [{ jobId: "x" }, "value_invalid"],
        [{ shares: Array(21).fill({}) }, "value_invalid"],
        [{ shares: [null] }, "shares_invalid"],
        [{ shares: [{ staffId: "x", percent: "5" }] }, "shares_invalid"],
        [{ shares: [{ staffId: id(2), percent: 50 }] }, "shares_invalid"],
        [{ shares: [{ staffId: id(2), percent: "-5" }] }, "shares_invalid"],
      ],
    },
  },
  true,
);

describeSaves(
  "driver pay saves",
  {
    saveProfile: {
      run: d.saveProfile,
      door: "driver_pay_action",
      action: "save_profile",
      good: {
        name: "Own scooter",
        is_tips_pass_through: true,
        is_full_time: false,
        rules: [{ rule_type: "distance_band", amount: " 1,200.50 ", from_km: "", to_km: "5" }],
      },
      sends: {
        profile_id: null,
        name: "Own scooter",
        is_tips_pass_through: true,
        is_full_time: false,
        // Empty boxes are left out; the database works with clean numbers only.
        rules: [{ rule_type: "distance_band", amount: "1200.50", to_km: "5" }],
      },
      refuses: [
        [null, "value_invalid"],
        [{ profile_id: "x" }, "value_invalid"],
        [{ name: "x".repeat(81) }, "value_invalid"],
        [{ is_full_time: "no" }, "value_invalid"],
        [{ rules: null }, "value_invalid"],
        [{ rules: Array(31).fill({ rule_type: "a" }) }, "value_invalid"],
        [{ rules: [{ amount: "5" }] }, "value_invalid"],
        [{ rules: [{ rule_type: "a", "Bad key": "5" }] }, "value_invalid"],
        [{ rules: [{ rule_type: "a", amount: "five" }] }, "value_invalid"],
        [{ rules: [{ rule_type: "a", amount: 5 }] }, "value_invalid"],
      ],
    },
    setProfileActive: {
      run: d.setProfileActive,
      door: "driver_pay_action",
      action: "set_profile_active",
      good: { profileId: id(1), isActive: true },
      sends: { profile_id: id(1), is_active: true },
      refuses: [[{ profileId: "" }, "value_invalid"]],
    },
    "assignDriver, a person of the company": {
      run: d.assignDriver,
      door: "driver_pay_action",
      action: "assign_driver",
      good: { profileId: id(1), driverId: id(2), kind: "staff", on: true },
      sends: { profile_id: id(1), staff_id: id(2), external_driver_id: null, on: true },
      refuses: [
        [{ driverId: "x" }, "value_invalid"],
        [{ kind: "robot" }, "value_invalid"],
      ],
    },
    "assignDriver, an outside driver": {
      run: d.assignDriver,
      door: "driver_pay_action",
      action: "assign_driver",
      good: { profileId: id(1), driverId: id(2), kind: "external", on: false },
      sends: { profile_id: id(1), staff_id: null, external_driver_id: id(2), on: false },
      refuses: [[{ on: "no" }, "value_invalid"]],
    },
    "overridePayout, also down to nothing": {
      run: d.overridePayout,
      door: "driver_pay_action",
      action: "override",
      good: { payoutId: id(1), amount: "0", reason: "Did not go" },
      sends: { payout_id: id(1), amount: "0", reason: "Did not go" },
      refuses: [
        [{ payoutId: "x" }, "value_invalid"],
        [{ reason: "" }, "value_invalid"],
        [{ amount: "-1" }, "amount_invalid"],
      ],
    },
    enterPayout: {
      run: d.enterPayout,
      door: "driver_pay_action",
      action: "enter",
      good: { jobId: id(1), amount: "1,000", reason: "Agreed by phone", requestKey: KEY },
      sends: { job_id: id(1), amount: "1000", reason: "Agreed by phone", request_key: KEY },
      refuses: [
        [{ requestKey: null }, "value_invalid"],
        [{ reason: LONG }, "value_invalid"],
        [{ amount: "0" }, "amount_invalid"],
        [{ amount: 7 }, "amount_invalid"],
      ],
    },
    approvePayouts: {
      run: d.approvePayouts,
      door: "driver_pay_action",
      action: "approve",
      good: [id(1)],
      sends: { payout_ids: [id(1)] },
      refuses: [
        [[], "value_invalid"],
        [many(201), "value_invalid"],
      ],
    },
    settlePayouts: {
      run: d.settlePayouts,
      door: "driver_pay_action",
      action: "settle",
      good: [id(1)],
      sends: { payout_ids: [id(1)] },
      refuses: [
        ["all", "value_invalid"],
        [["x"], "value_invalid"],
      ],
    },
    correctPayout: {
      run: d.correctPayout,
      door: "driver_pay_action",
      action: "correct",
      good: {
        payoutId: id(1),
        direction: "minus",
        amount: "5",
        reason: "Paid twice",
        requestKey: KEY,
      },
      sends: {
        payout_id: id(1),
        direction: "minus",
        amount: "5",
        reason: "Paid twice",
        request_key: KEY,
      },
      refuses: [
        [{ reason: null }, "value_invalid"],
        [{ direction: "down" }, "value_invalid"],
        [{ amount: "" }, "amount_invalid"],
      ],
    },
    recordTip: {
      run: d.recordTip,
      door: "driver_pay_action",
      action: "record_tip",
      good: {
        jobId: id(1),
        modeId: id(2),
        amount: "20",
        reference: "",
        collectedByDriverId: id(3),
        requestKey: KEY,
      },
      sends: {
        job_id: id(1),
        payment_mode_id: id(2),
        amount: "20",
        reference: null,
        collected_by_staff_id: null,
        collected_by_external_driver_id: id(3),
        request_key: KEY,
      },
      refuses: [
        [{ modeId: "cash" }, "value_invalid"],
        [{ amount: "0" }, "amount_invalid"],
        [{ reference: "x".repeat(81) }, "reference_invalid"],
        [{ collectedByStaffId: "me" }, "value_invalid"],
      ],
    },
  },
  true,
);

describeSaves(
  "incentive calculator",
  {
    saveCalculatorSwitch: {
      run: c.saveCalculatorSwitch,
      door: "incentive_calculator_action",
      action: "save_settings",
      good: true,
      sends: { is_on: true },
      refuses: [["on", "value_invalid"]],
    },
  },
  true,
);

describeReads("earnings and driver pay reads", {
  loadRule: {
    run: e.loadRule,
    fn: "earnings_rule",
    good: id(1),
    asks: { p_rule_id: id(1) },
    refuses: ["x"],
  },
  loadLines: {
    run: e.loadLines,
    fn: "earnings_lines",
    good: { status: "approved", month: "2026-12" },
    asks: { p_status: "approved", p_staff_id: null, p_month: "2026-12", p_branch_id: null },
    refuses: [{ status: "all" }, { staffId: "me" }, { branchId: 1 }, { month: "December" }],
  },
  loadMine: {
    run: e.loadMine,
    fn: "earnings_mine",
    good: "2026-12",
    asks: { p_month: "2026-12" },
    refuses: ["2026"],
  },
  loadJobEarnings: {
    run: e.loadJobEarnings,
    fn: "earnings_job",
    good: id(1),
    asks: { p_job_id: id(1) },
    refuses: [null],
  },
  previewSettle: {
    run: e.previewSettle,
    fn: "earnings_settle_preview",
    good: [id(1), id(2)],
    asks: { p_line_ids: [id(1), id(2)] },
    refuses: [[], ["x"], many(501), null],
  },
  loadProfiles: {
    run: d.loadProfiles,
    fn: "driver_pay_profiles",
    good: undefined,
    asks: {},
    refuses: [],
  },
  loadPayouts: {
    run: d.loadPayouts,
    fn: "driver_pay_payouts",
    good: { branchId: id(1), from: "2026-12-01" },
    asks: { p_status: null, p_branch_id: id(1), p_from: "2026-12-01", p_to: null },
    refuses: [{ status: "all" }, { branchId: "x" }, { from: "1 Dec" }, { to: "1 Dec" }],
  },
  loadJobDriverPay: {
    run: d.loadJobDriverPay,
    fn: "driver_pay_job",
    good: id(1),
    asks: { p_job_id: id(1) },
    refuses: [""],
  },
});

describe("previews change nothing and say why they refuse", () => {
  const signedOut = async (run: () => Promise<unknown>) => {
    world.me = null;
    expect(await run()).toEqual({ ok: false, errors: ["not_signed_in"] });
    world.me = { kind: "staff" };
  };

  it("an earnings rule", async () => {
    const good = {
      rule: { basis: "flat_per_job" },
      jobNumber: " PD-7 ",
      amount: "1,000",
      teamSize: 2,
    };
    expect(await e.previewRule(good)).toMatchObject({ ok: true });
    expect(world.own).toHaveBeenCalledExactlyOnceWith("earnings_preview", {
      p_rule: { basis: "flat_per_job" },
      p_job_number: "PD-7",
      p_amount: "1000",
      p_team_size: 2,
      p_with_lead: false,
      p_month_so_far: null,
    });
    world.own.mockClear();
    expect(await e.previewRule({ ...good, rule: null })).toEqual({
      ok: false,
      errors: ["value_invalid"],
    });
    for (const bad of [{ amount: "x" }, { teamSize: 0 }, { teamSize: 11 }, { teamSize: 1.5 }])
      expect(await e.previewRule({ ...good, ...bad })).toEqual({
        ok: false,
        errors: ["amount_invalid"],
      });
    await signedOut(() => e.previewRule(good));
    expect(world.own).not.toHaveBeenCalled();
    world.own.mockResolvedValue({ data: null, error: { code: "42501" } });
    expect(await e.previewRule({ rule: {}, monthSoFar: "5" })).toEqual({
      ok: false,
      errors: ["not_allowed"],
    });
  });

  it("a driver pay profile", async () => {
    const good = { rules: [], tipsPassThrough: true, distance: "4", orderValue: "", tip: "1,0" };
    expect(await d.previewProfile(good)).toMatchObject({ ok: true });
    expect(world.own).toHaveBeenCalledExactlyOnceWith("driver_pay_preview", {
      p_rules: [],
      p_tips_pass_through: true,
      p_distance: "4",
      p_order_value: null,
      p_delivery_fee: null,
      p_tip: "10",
    });
    world.own.mockClear();
    for (const bad of [{ rules: null }, { tipsPassThrough: 1 }, { distance: "far" }])
      expect(await d.previewProfile({ ...good, ...bad })).toEqual({
        ok: false,
        errors: ["value_invalid"],
      });
    await signedOut(() => d.previewProfile(good));
    expect(world.own).not.toHaveBeenCalled();
    world.own.mockResolvedValue({ data: null, error: null });
    expect(await d.previewProfile(good)).toEqual({ ok: false, errors: ["not_allowed"] });
    world.own.mockResolvedValue({ data: null, error: { hint: "x" } });
    expect(await d.previewProfile(good)).toEqual({ ok: false, errors: ["failed"] });
  });

  it("a month of the incentive calculator", async () => {
    const good = { ruleId: id(1), workspaceId: id(2), avgSale: "" };
    expect(await c.loadMonth(good)).toMatchObject({ ok: true });
    expect(world.own).toHaveBeenCalledExactlyOnceWith("incentive_calculator", {
      p_rule_id: id(1),
      p_workspace_id: id(2),
      p_avg_sale: null,
    });
    world.own.mockClear();
    for (const bad of [null, { ...good, ruleId: "x" }, { ...good, avgSale: "a lot" }])
      expect(await c.loadMonth(bad)).toEqual({ ok: false, errors: ["value_invalid"] });
    await signedOut(() => c.loadMonth(good));
    expect(world.own).not.toHaveBeenCalled();
    world.own.mockResolvedValue({ data: null, error: null });
    expect(await c.loadMonth({ ...good, avgSale: "1,200" })).toEqual({
      ok: false,
      errors: ["failed"],
    });
    expect(world.own.mock.calls[0]![1].p_avg_sale).toBe("1200");
  });
});
