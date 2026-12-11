import { describe, expect, it } from "vitest";
import { bellDelay } from "./NotificationBell";

describe("bell timing (DL-2831)", () => {
  it("asks every 20 seconds on screen and every 30 seconds in a hidden tab, never stopping", () => {
    expect(bellDelay("visible")).toBe(20_000);
    expect(bellDelay("hidden")).toBe(30_000);
  });
});
