import { describe, expect, it } from "vitest";
import {
  codeAnswerKey,
  formatPoints,
  parseMinimum,
  parseMonths,
  parsePercent,
  parsePoints,
  pointsErrorKeys,
} from "./model";

describe("loyalty model", () => {
  it("reads points like money: above zero, two decimals at most", () => {
    expect(parsePoints("40")).toBe("40");
    expect(parsePoints(" 12.5 ")).toBe("12.5");
    for (const bad of ["0", "-1", "1.234", "abc", "", null, "1234567890"])
      expect(parsePoints(bad)).toBeNull();
  });
  it("reads the settings numbers", () => {
    expect(parsePercent("1")).toBe("1");
    expect(parsePercent("100")).toBe("100");
    expect(parsePercent("100.01")).toBeNull();
    expect(parseMonths("12")).toBe(12);
    expect(parseMonths("0")).toBeNull();
    expect(parseMonths("121")).toBeNull();
    expect(parseMinimum("0")).toBe("0");
    expect(parseMinimum("0.00")).toBe("0");
    expect(parseMinimum("50")).toBe("50");
    expect(parseMinimum("-5")).toBeNull();
  });
  it("shows whole points without decimals", () => {
    expect(formatPoints(10)).toBe("10");
    expect(formatPoints("12.5")).toBe("12.50");
    expect(formatPoints(-15)).toBe("-15");
  });
  it("turns refusals and code answers into language keys", () => {
    expect(pointsErrorKeys({ hint: "points_need_manager", code: "42501" })).toEqual([
      "points_need_manager",
    ]);
    expect(pointsErrorKeys({ hint: "other", code: "42501" })).toEqual(["not_allowed"]);
    expect(pointsErrorKeys({ code: "P0002" })).toEqual(["not_found"]);
    expect(codeAnswerKey("wrong")).toBe("points_code_wrong");
    expect(codeAnswerKey("too_many_tries")).toBe("points_code_too_many_tries");
    expect(codeAnswerKey("nonsense")).toBe("failed");
  });
});
