import { describe, expect, it } from "vitest";
import { describeSaves, id, KEY, replaceWorld, world } from "../../../../tests/unit/support/saves";

replaceWorld();
const o = await import("./actions");

const settings = {
  workspaceId: id(1),
  promisedMinutes: " 60 ",
  compensationKind: "points",
  compensationPoints: "1,000",
  compensationVoucherId: "left over",
  needsApproval: true,
  urgentSurchargeAmount: "40",
};

describeSaves(
  "delivery offer saves",
  {
    "setUrgent, one order": {
      run: o.setUrgent,
      door: "offers_action",
      action: "set_urgent",
      good: { jobIds: [id(1)], isUrgent: true, reason: " ", requestKey: KEY },
      sends: { job_id: id(1), is_urgent: true, reason: null, request_key: KEY },
      refuses: [
        [null, "value_invalid"],
        [{ jobIds: [] }, "value_invalid"],
        [{ jobIds: Array(11).fill(id(1)) }, "value_invalid"],
        [{ jobIds: ["x"] }, "value_invalid"],
        [{ isUrgent: "yes" }, "value_invalid"],
        [{ requestKey: "" }, "value_invalid"],
      ],
    },
    "setUrgent, every order of one first entry": {
      run: o.setUrgent,
      door: "offers_action",
      action: "set_urgent",
      good: { jobIds: [id(1), id(2)], isUrgent: false, reason: "Can wait", requestKey: KEY },
      sends: { job_ids: [id(1), id(2)], is_urgent: false, reason: "Can wait", request_key: KEY },
      refuses: [],
    },
    addFreeDelivery: {
      run: o.addFreeDelivery,
      door: "offers_action",
      action: "add_free_delivery",
      good: {
        customerId: id(1),
        workspaceIds: [id(2)],
        endsAt: "2026-12-31T18:30:00+05:30",
        reason: "Regular customer",
        requestKey: KEY,
      },
      sends: {
        customer_id: id(1),
        workspace_ids: [id(2)],
        ends_at: "2026-12-31T13:00:00.000Z",
        reason: "Regular customer",
        request_key: KEY,
      },
      refuses: [
        [{ customerId: "x" }, "value_invalid"],
        [{ workspaceIds: ["x"] }, "value_invalid"],
        [{ workspaceIds: Array(51).fill(id(2)) }, "value_invalid"],
        [{ workspaceIds: [] }, "workspace_required"],
        [{ reason: " " }, "reason_required"],
        [{ endsAt: "soon" }, "ends_invalid"],
      ],
    },
    "addFreeDelivery without an end": {
      run: o.addFreeDelivery,
      door: "offers_action",
      action: "add_free_delivery",
      good: {
        customerId: id(1),
        workspaceIds: [id(2)],
        endsAt: null,
        reason: "R",
        requestKey: KEY,
      },
      sends: {
        customer_id: id(1),
        workspace_ids: [id(2)],
        ends_at: null,
        reason: "R",
        request_key: KEY,
      },
      refuses: [],
    },
    removeFreeDelivery: {
      run: o.removeFreeDelivery,
      door: "offers_action",
      action: "remove_free_delivery",
      good: { entitlementId: id(1), reason: "Moved" },
      sends: { entitlement_id: id(1), reason: "Moved" },
      refuses: [
        [{ entitlementId: "x" }, "value_invalid"],
        [{ reason: "" }, "reason_required"],
      ],
    },
    "decideCompensation, approve": {
      run: o.decideCompensation,
      door: "offers_action",
      action: "approve_compensation",
      good: { compensationId: id(1), approve: true, reason: null },
      sends: { compensation_id: id(1), reason: null },
      refuses: [[{ approve: 1 }, "value_invalid"]],
    },
    "decideCompensation, decline": {
      run: o.decideCompensation,
      door: "offers_action",
      action: "decline_compensation",
      good: { compensationId: id(1), approve: false, reason: "Was on time" },
      sends: { compensation_id: id(1), reason: "Was on time" },
      refuses: [[{ reason: null }, "reason_required"]],
    },
    "saveOffersSettings, points": {
      run: o.saveOffersSettings,
      door: "offers_action",
      action: "save_settings",
      good: settings,
      sends: {
        workspace_id: id(1),
        promised_minutes: "60",
        compensation_kind: "points",
        compensation_points: "1000",
        compensation_voucher_id: null,
        needs_approval: true,
        urgent_surcharge_amount: "40",
      },
      refuses: [
        [null, "value_invalid"],
        [{ compensationKind: "cash" }, "value_invalid"],
        [{ needsApproval: "yes" }, "value_invalid"],
        [{ promisedMinutes: 60 }, "value_invalid"],
        [{ promisedMinutes: "soon" }, "minutes_invalid"],
        [{ compensationPoints: "0" }, "points_invalid"],
        [{ compensationKind: "voucher" }, "voucher_invalid"],
        [{ urgentSurchargeAmount: "" }, "amount_invalid"],
      ],
    },
    "saveOffersSettings, a voucher": {
      run: o.saveOffersSettings,
      door: "offers_action",
      action: "save_settings",
      good: { ...settings, compensationKind: "voucher", compensationVoucherId: id(3) },
      sends: {
        workspace_id: id(1),
        promised_minutes: "60",
        compensation_kind: "voucher",
        compensation_points: null,
        compensation_voucher_id: id(3),
        needs_approval: true,
        urgent_surcharge_amount: "40",
      },
      refuses: [],
    },
  },
  true,
);

describe("freeDeliveryFor", () => {
  it("asks for a full mobile number only, as the signed-in person", async () => {
    world.own.mockResolvedValue({ data: [id(1)], error: null });
    expect(await o.freeDeliveryFor("+91 98765 43210")).toEqual([id(1)]);
    expect(world.own).toHaveBeenCalledExactlyOnceWith("offers_free_delivery_for", {
      p_mobile: "919876543210",
    });
    world.own.mockClear();
    expect(await o.freeDeliveryFor("98765")).toEqual([]);
    world.me = null;
    expect(await o.freeDeliveryFor("9876543210")).toEqual([]);
    expect(world.own).not.toHaveBeenCalled();
  });
});
