import { describe, expect, it } from "vitest";
import {
  isDay,
  isWalletCode,
  linesTotal,
  membershipErrorKeys,
  parseMoney,
  parseWhole,
} from "./model";

describe("memberships model", () => {
  it("reads the database refusal by its hint, else by its code", () => {
    expect(membershipErrorKeys({ hint: "visit_none_left" })).toEqual(["visit_none_left"]);
    expect(membershipErrorKeys({ hint: "unknown", code: "42501" })).toEqual(["not_allowed"]);
    expect(membershipErrorKeys({ code: "P0002" })).toEqual(["not_found"]);
    expect(membershipErrorKeys(null)).toEqual(["failed"]);
  });
  it("parses money, allowing zero only for a free package", () => {
    expect(parseMoney("1,500.50")).toBe("1500.50");
    expect(parseMoney("0")).toBeNull();
    expect(parseMoney("0", true)).toBe("0");
    expect(parseMoney("12.345")).toBeNull();
    expect(parseMoney("-5")).toBeNull();
  });
  it("parses whole numbers within bounds", () => {
    expect(parseWhole("365", 1, 3650)).toBe(365);
    expect(parseWhole("0", 1, 10)).toBeNull();
    expect(parseWhole("2.5", 1, 10)).toBeNull();
  });
  it("adds payment lines to the paisa", () => {
    expect(linesTotal([{ amount: "999.90" }, { amount: "0.10" }])).toBe(1000);
    expect(linesTotal([{ amount: "x" }])).toBe(0);
  });
  it("checks days and wallet codes", () => {
    expect(isDay("2026-12-31")).toBe(true);
    expect(isDay("31-12-2026")).toBe(false);
    expect(isWalletCode("a".repeat(43))).toBe(true);
    expect(isWalletCode("short")).toBe(false);
    expect(isWalletCode(`${"a".repeat(42)}/`)).toBe(false);
  });
});
