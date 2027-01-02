import { describeSaves, id, KEY, replaceWorld } from "../../../../tests/unit/support/saves";

replaceWorld();
const v = await import("./actions");

describeSaves(
  "voucher saves",
  {
    switchVoucher: {
      run: v.switchVoucher,
      door: "vouchers_action",
      action: "switch",
      good: { id: id(1), isActive: false },
      sends: { id: id(1), is_active: false },
      refuses: [
        [null, "value_invalid"],
        [{ id: "x" }, "value_invalid"],
        [{ isActive: "no" }, "value_invalid"],
      ],
    },
    makeCoupons: {
      run: v.makeCoupons,
      door: "vouchers_action",
      action: "make_coupons",
      good: { voucherId: id(1), count: "1000" },
      sends: { voucher_id: id(1), count: "1000" },
      refuses: [
        [{ voucherId: "x" }, "value_invalid"],
        [{ count: "1001" }, "coupon_count_invalid"],
        [{ count: "" }, "coupon_count_invalid"],
      ],
    },
    removeVoucher: {
      run: v.removeVoucher,
      door: "vouchers_action",
      action: "remove",
      good: { jobId: id(1), reason: " Wrong one ", requestKey: KEY },
      sends: { job_id: id(1), reason: "Wrong one", request_key: KEY },
      refuses: [
        [{ jobId: "x" }, "value_invalid"],
        [{ reason: "" }, "reason_required"],
      ],
    },
    setVip: {
      run: v.setVip,
      door: "vouchers_action",
      action: "set_vip",
      good: { customerId: id(1), isVip: true },
      sends: { customer_id: id(1), is_vip: true },
      refuses: [
        [{ customerId: "x" }, "value_invalid"],
        [{ isVip: 1 }, "value_invalid"],
      ],
    },
    saveVipSettings: {
      run: v.saveVipSettings,
      door: "vouchers_action",
      action: "vip_settings",
      good: { autoVipSalesAmount: "10,000" },
      sends: { auto_vip_sales_amount: "10000" },
      refuses: [
        [null, "value_invalid"],
        [{ autoVipSalesAmount: "a lot" }, "amount_invalid"],
      ],
    },
    "saveVipSettings, by hand only": {
      run: v.saveVipSettings,
      door: "vouchers_action",
      action: "vip_settings",
      good: { autoVipSalesAmount: "" },
      sends: { auto_vip_sales_amount: "" },
      refuses: [],
    },
  },
  true,
);
