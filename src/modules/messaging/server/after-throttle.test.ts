import { describe, expect, it } from "vitest";
import { AFTER_EVERY_MS, afterWorkDue } from "./after-throttle";

describe("bell after-work throttle (DL-2831)", () => {
  it("runs once per company per 25 seconds", () => {
    const t0 = 1_000_000;
    expect(afterWorkDue("a", t0)).toBe(true);
    expect(afterWorkDue("a", t0 + 1_000)).toBe(false);
    expect(afterWorkDue("b", t0 + 1_000)).toBe(true);
    expect(afterWorkDue("a", t0 + AFTER_EVERY_MS)).toBe(true);
  });
  it("runs again if the clock goes backwards", () => {
    expect(afterWorkDue("c", 5_000_000)).toBe(true);
    expect(afterWorkDue("c", 4_000_000)).toBe(true);
  });
});
