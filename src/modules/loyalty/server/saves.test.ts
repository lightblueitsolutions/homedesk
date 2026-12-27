import { describeSaves, id, KEY, replaceWorld } from "../../../../tests/unit/support/saves";

replaceWorld();
const p = await import("./actions");

describeSaves(
  "points saves",
  {
    advanceToPoints: {
      run: p.advanceToPoints,
      door: "points_action",
      action: "advance_to_points",
      good: { jobId: id(1), points: "40", reason: " Paid too much ", requestKey: KEY },
      sends: { job_id: id(1), points: "40", reason: "Paid too much", request_key: KEY },
      refuses: [
        [null, "value_invalid"],
        [{ jobId: "x" }, "value_invalid"],
        [{ requestKey: "" }, "value_invalid"],
        [{ points: "0" }, "amount_invalid"],
        [{ points: "-4" }, "amount_invalid"],
        [{ reason: " " }, "reason_required"],
        [{ reason: "x".repeat(301) }, "reason_required"],
      ],
    },
    givePointsBack: {
      run: p.givePointsBack,
      door: "points_action",
      action: "give_back",
      good: { paymentId: id(1), points: "5", reason: "Not used", requestKey: KEY },
      sends: { payment_id: id(1), points: "5", reason: "Not used", request_key: KEY },
      refuses: [
        [{ paymentId: "x" }, "value_invalid"],
        [{ points: "" }, "amount_invalid"],
        [{ reason: null }, "reason_required"],
      ],
    },
    correctPoints: {
      run: p.correctPoints,
      door: "points_action",
      action: "correct",
      good: {
        customerId: id(1),
        direction: "minus",
        points: "5",
        reason: "Typed twice",
        requestKey: KEY,
      },
      sends: {
        customer_id: id(1),
        direction: "minus",
        points: "5",
        reason: "Typed twice",
        request_key: KEY,
      },
      refuses: [
        [{ customerId: "x" }, "value_invalid"],
        [{ direction: "down" }, "value_invalid"],
        [{ points: "five" }, "amount_invalid"],
        [{ reason: "" }, "reason_required"],
      ],
    },
  },
  true,
);
