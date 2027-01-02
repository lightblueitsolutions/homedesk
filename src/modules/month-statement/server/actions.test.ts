import { describe, expect, it } from "vitest";
import { describeSaves, KEY, replaceWorld, world } from "../../../../tests/unit/support/saves";

replaceWorld();
const { saveLeftShown } = await import("./actions");

describeSaves(
  "month statement",
  {
    saveLeftShown: {
      run: saveLeftShown,
      door: "month_statement_action",
      action: "save_left",
      good: { isShown: true },
      sends: { is_shown: true },
      refuses: [
        [{ isShown: "true" }, "value_invalid"],
        [{ isShown: null }, "value_invalid"],
        [null, "value_invalid"],
      ],
    },
  },
  true,
  (error) => ({ ok: false, error }),
);

describe("showing what is left", () => {
  it("is for the Owner only, whatever other rights somebody has", async () => {
    world.me = { kind: "staff", isOwner: false, tenantId: "t1" };
    world.permissions = new Set(["insights.view", "money.view_all_cash"]);
    expect(await saveLeftShown({ isShown: true }, KEY)).toEqual({
      ok: false,
      error: "not_allowed",
    });
    expect(world.door).not.toHaveBeenCalled();
  });
});
