import { describe, expect, it } from "vitest";
import { pickerBranches } from "./names";

const row = (id: string, name: string, is_active = true) => ({ id, name, is_active });

describe("the locations in the top-bar picker (DL-3460, DL-3461)", () => {
  it("lists only active locations the person works in, by name", () => {
    const profile = {
      rail_tone: "light",
      tenants: {
        branches: [
          row("c", "Zeta"),
          row("a", "Alpha"),
          row("b", "Old", false),
          row("x", "Not mine"),
        ],
      },
    };
    expect(pickerBranches(profile, ["a", "b", "c"])).toEqual([
      { id: "a", name: "Alpha" },
      { id: "c", name: "Zeta" },
    ]);
  });

  it("gives an empty list when the read failed or carried no locations", () => {
    expect(pickerBranches(null, ["a"])).toEqual([]);
    expect(pickerBranches({ rail_tone: "light" }, ["a"])).toEqual([]);
    expect(pickerBranches({ tenants: null }, ["a"])).toEqual([]);
  });
});
