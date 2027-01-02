import { describe, expect, it } from "vitest";
import { pickerBranches, shortNameOf } from "./names";

const row = (id: string, name: string, is_active = true) => ({ id, name, is_active });

describe("the locations in the top-bar picker (DL-3460, DL-3461)", () => {
  it("lists only active locations the person works in, by name", () => {
    const rows = [
      row("c", "Zeta"),
      row("a", "Alpha"),
      row("b", "Old", false),
      row("x", "Not mine"),
    ];
    expect(pickerBranches(rows, ["a", "b", "c"])).toEqual([
      { id: "a", name: "Alpha" },
      { id: "c", name: "Zeta" },
    ]);
  });

  it("calls each by its short name, in the order people read (standard 3.3)", () => {
    const rows = [
      { ...row("a", "Alpha Service Centre"), short_name: "Zed" },
      { ...row("b", "Beta Service Centre"), short_name: null },
    ];
    expect(pickerBranches(rows, ["a", "b"])).toEqual([
      { id: "b", name: "Beta Service Ce" },
      { id: "a", name: "Zed" },
    ]);
  });

  it("goes by the first 15 characters of the name until it has a short name", () => {
    expect(shortNameOf({ name: " Fourteen chars and" })).toBe("Fourteen chars");
    expect(shortNameOf({ name: "North", short_name: "N" })).toBe("N");
  });

  it("gives an empty list when the read failed or carried no locations", () => {
    expect(pickerBranches(null, ["a"])).toEqual([]);
    expect(pickerBranches(undefined, ["a"])).toEqual([]);
    expect(pickerBranches([], ["a"])).toEqual([]);
  });
});
