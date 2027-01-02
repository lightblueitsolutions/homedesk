import { describe, expect, it } from "vitest";
import {
  describeReads,
  describeSaves,
  id,
  replaceWorld,
  world,
} from "../../../../tests/unit/support/saves";

replaceWorld();
const r = await import("./actions");

const LONG = "x".repeat(301);
const settings = {
  isOn: true,
  referrerPoints: "1,00",
  newCustomerReward: "none",
  newCustomerPoints: "",
  promoterPay: "50.5",
};

describeSaves(
  "referral saves",
  {
    saveReferralSettings: {
      run: r.saveReferralSettings,
      door: "referrals_action",
      action: "save_settings",
      good: { ...settings, newCustomerVoucherId: id(9) },
      sends: {
        is_referrals_on: true,
        referrer_reward_points: "100",
        new_customer_reward: "none",
        new_customer_reward_points: "",
        // A voucher left over from another choice is not sent.
        new_customer_voucher_id: null,
        promoter_pay_amount: "50.5",
      },
      refuses: [
        [{ isOn: "on" }, "value_invalid"],
        [{ referrerPoints: "" }, "points_invalid"],
        [{ referrerPoints: "-5" }, "points_invalid"],
        [{ newCustomerPoints: "x" }, "new_points_invalid"],
        [{ promoterPay: "x" }, "amount_invalid"],
        [{ newCustomerReward: "cash" }, "value_invalid"],
        [{ newCustomerReward: "voucher", newCustomerVoucherId: "" }, "voucher_invalid"],
      ],
    },
    "savePromoter, someone outside the company": {
      run: r.savePromoter,
      door: "referrals_action",
      action: "save_promoter",
      good: { name: " Asha ", mobile: "+91 98765-43210" },
      sends: { id: null, staff_id: null, name: "Asha", mobile: "+919876543210", is_active: true },
      refuses: [
        [null, "value_invalid"],
        [{ id: "x" }, "value_invalid"],
        [{ staffId: "x" }, "value_invalid"],
        [{ isActive: "yes" }, "value_invalid"],
        [{ mobile: "12" }, "mobile_invalid"],
      ],
    },
    "savePromoter, a person of the company: their own mobile stays": {
      run: r.savePromoter,
      door: "referrals_action",
      action: "save_promoter",
      good: { id: id(1), staffId: id(2), mobile: "12", isActive: false },
      sends: { id: id(1), staff_id: id(2), name: "", mobile: null, is_active: false },
      refuses: [],
    },
    "recordReferral, by a customer": {
      run: r.recordReferral,
      door: "referrals_action",
      action: "record",
      good: { jobId: id(1), kind: "customer", referrerId: id(2) },
      sends: { job_id: id(1), referrer_customer_id: id(2), promoter_id: null },
      refuses: [
        [{ jobId: "x" }, "value_invalid"],
        [{ kind: "friend" }, "value_invalid"],
        [{ referrerId: null }, "value_invalid"],
      ],
    },
    "recordReferral, by a promoter": {
      run: r.recordReferral,
      door: "referrals_action",
      action: "record",
      good: { jobId: id(1), kind: "promoter", referrerId: id(2) },
      sends: { job_id: id(1), referrer_customer_id: null, promoter_id: id(2) },
      refuses: [],
    },
    cancelReferral: {
      run: r.cancelReferral,
      door: "referrals_action",
      action: "cancel",
      good: { referralId: id(1), reason: " Same family " },
      sends: { referral_id: id(1), reason: "Same family" },
      refuses: [
        [{ reason: 5 }, "value_invalid"],
        [{ reason: " " }, "reason_required"],
        [{ reason: LONG }, "reason_required"],
      ],
    },
    "decidePromoterPay, approve": {
      run: r.decidePromoterPay,
      door: "referrals_action",
      action: "approve",
      good: { ids: [id(1)], approve: true },
      sends: { line_ids: [id(1)] },
      refuses: [
        [{ ids: [] }, "value_invalid"],
        [{ ids: Array(501).fill(id(1)) }, "value_invalid"],
        [{ approve: "yes" }, "value_invalid"],
      ],
    },
    "decidePromoterPay, reject": {
      run: r.decidePromoterPay,
      door: "referrals_action",
      action: "reject",
      good: { ids: [id(1)], approve: false, reason: "Not new" },
      sends: { line_ids: [id(1)], reason: "Not new" },
      refuses: [
        [{ reason: undefined }, "reason_required"],
        [{ reason: LONG }, "reason_required"],
      ],
    },
    settlePromoterPay: {
      run: r.settlePromoterPay,
      door: "referrals_action",
      action: "settle",
      good: { ids: [id(1), id(2)], note: " Paid by bank ", total: 450 },
      sends: { line_ids: [id(1), id(2)], note: "Paid by bank", total: "450.00" },
      refuses: [
        [{ ids: "all" }, "value_invalid"],
        [{ note: "x".repeat(201) }, "note_invalid"],
        [{ total: "450" }, "value_invalid"],
      ],
    },
  },
  true,
);

describeReads("referral reads", {
  loadJobReferral: {
    run: r.loadJobReferral,
    fn: "referral_for_job",
    good: id(1),
    asks: { p_job_id: id(1) },
    refuses: ["x"],
  },
  loadPromoterPay: {
    run: r.loadPromoterPay,
    fn: "promoter_pay_list",
    good: { month: "2026-12", mine: true },
    asks: { p_month: "2026-12", p_status: null, p_mine: true },
    refuses: [{ month: "Dec" }, { status: "all" }],
  },
});

describe("findReferrer", () => {
  it("looks a full mobile number up, and shows at most ten people", async () => {
    world.own.mockResolvedValue({ data: { matches: Array(12).fill({ name: "A" }) }, error: null });
    expect(await r.findReferrer("98765 43210")).toHaveLength(10);
    expect(world.own).toHaveBeenCalledExactlyOnceWith("referral_find", { p_mobile: "9876543210" });
  });
  it("looks nothing up for half a number, or for a person who is not signed in", async () => {
    expect(await r.findReferrer("987")).toEqual([]);
    expect(await r.findReferrer(9876543210)).toEqual([]);
    world.me = null;
    expect(await r.findReferrer("9876543210")).toEqual([]);
    expect(world.own).not.toHaveBeenCalled();
  });
});
