import { describe, expect, it } from "vitest";
import { cleanDailyTime, idleToParts, partsToIdle } from "./sign-in-rules-model";

describe("sign-out rules (standard 6.1 §5.5)", () => {
  it("shows whole days as days and the rest as hours", () => {
    expect(idleToParts(480)).toEqual({ amount: "8", unit: "hours" });
    expect(idleToParts(1440)).toEqual({ amount: "1", unit: "days" });
    expect(idleToParts(43200)).toEqual({ amount: "30", unit: "days" });
    expect(idleToParts(2160)).toEqual({ amount: "36", unit: "hours" });
    expect(idleToParts(30)).toEqual({ amount: "0.5", unit: "hours" });
  });

  it("accepts 1 hour to 30 days only", () => {
    expect(partsToIdle("1", "hours")).toBe(60);
    expect(partsToIdle("8", "hours")).toBe(480);
    expect(partsToIdle("30", "days")).toBe(43200);
    expect(partsToIdle("720", "hours")).toBe(43200);
    expect(partsToIdle("0", "hours")).toBeNull();
    expect(partsToIdle("31", "days")).toBeNull();
    expect(partsToIdle("721", "hours")).toBeNull();
    expect(partsToIdle("1.5", "hours")).toBeNull();
    expect(partsToIdle("", "hours")).toBeNull();
  });

  it("keeps a daily time only as HH:MM", () => {
    expect(cleanDailyTime("23:30")).toBe("23:30");
    expect(cleanDailyTime(" 07:05 ")).toBe("07:05");
    expect(cleanDailyTime("24:00")).toBeNull();
    expect(cleanDailyTime("7:05")).toBeNull();
    expect(cleanDailyTime("")).toBeNull();
  });
});
