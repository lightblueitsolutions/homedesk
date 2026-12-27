import { beforeEach, describe, expect, it } from "vitest";
import {
  describeSaves,
  id,
  KEY,
  replaceWorld,
  world,
} from "../../../../../tests/unit/support/saves";

replaceWorld();
const { matchBills } = await import("./actions");

const good = {
  branchId: id(1),
  from: "2026-12-01",
  to: "2026-12-20",
  fileName: "bills\ndecember.csv",
  columns: { number: 0, amount: 1 },
  lines: { first: "2026-12-01", lines: [[2, "INV-1", "500", 3]] },
};

describe("bill matching", () => {
  beforeEach(() => {
    world.permissions.add("insights.reconciliation_upload");
    world.door.mockResolvedValue({ data: { id: id(5) }, error: null });
  });

  describeSaves(
    "the one save",
    {
      matchBills: {
        run: matchBills,
        door: "reconciliation_action",
        action: "compare",
        good,
        sends: {
          branch_id: id(1),
          from: "2026-12-01",
          to: "2026-12-20",
          file_name: "bills december.csv",
          column_map: { number: 0, amount: 1 },
          rows: [[2, "INV-1", "500", "2026-12-04"]],
        },
        refuses: [
          [{ lines: null }, "value_invalid"],
          [{ from: "1 Dec" }, "dates_invalid"],
          [{ to: "" }, "dates_invalid"],
        ],
      },
    },
    true,
    (error) => ({ ok: false, error }),
  );

  it("needs the permission before anything is read or sent", async () => {
    world.permissions.clear();
    expect(await matchBills(good as never, KEY)).toEqual({ ok: false, error: "not_allowed" });
    expect(world.door).not.toHaveBeenCalled();
  });
  it("gives the database's own reason when it is a known one", async () => {
    world.door.mockResolvedValue({ data: null, error: { hint: "period_too_long" } });
    expect(await matchBills(good as never, KEY)).toEqual({ ok: false, error: "period_too_long" });
  });
});
