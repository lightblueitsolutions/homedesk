import { describe, expect, it } from "vitest";
import { dayIn, isoToZoned, shiftDay, zonedDayStart, zonedToIso } from "./days";

describe("calendar days in a company's time zone", () => {
  it("knows the day a moment falls on", () => {
    const at = new Date("2026-11-23T20:05:00Z");
    expect(dayIn("Asia/Kolkata", at)).toBe("2026-11-24");
    expect(dayIn("America/New_York", at)).toBe("2026-11-23");
  });
  it("moves by days across months and leap days", () => {
    expect(shiftDay("2026-12-31", 1)).toBe("2027-01-01");
    expect(shiftDay("2028-03-01", -1)).toBe("2028-02-29");
  });
  it("reads a typed time in the zone, and writes it back", () => {
    expect(zonedToIso("2026-11-24T10:30", "Asia/Kolkata")).toBe("2026-11-24T05:00:00.000Z");
    expect(isoToZoned("2026-11-24T05:00:00Z", "Asia/Kolkata")).toBe("2026-11-24T10:30");
    expect(zonedToIso("soon", "Asia/Kolkata")).toBeNull();
    // The day the clocks go back in New York: 10:30 is already winter time.
    expect(zonedToIso("2026-11-01T10:30", "America/New_York")).toBe("2026-11-01T15:30:00.000Z");
  });
  it("starts a day at its own midnight", () => {
    expect(zonedDayStart("2026-11-23", "Asia/Kolkata").toISOString()).toBe(
      "2026-11-22T18:30:00.000Z",
    );
    // Clocks change during this day; it still starts at summer-time midnight.
    expect(zonedDayStart("2026-11-01", "America/New_York").toISOString()).toBe(
      "2026-11-01T04:00:00.000Z",
    );
  });
});
