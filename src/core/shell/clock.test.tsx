import { act, render } from "@testing-library/react";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { Clock } from "./Clock";

// Standard 9.4 (DL-3400): the clock follows the company's time zone and formats, never the
// browser's, and shows the date only when the company switches it on.

function desktop() {
  vi.stubGlobal(
    "matchMedia",
    vi.fn().mockImplementation(() => ({
      matches: true,
      addEventListener: () => {},
      removeEventListener: () => {},
    })),
  );
}

describe("top-bar clock", () => {
  beforeEach(() => {
    vi.useFakeTimers();
    // 12 Dec 2026 10:15:30 UTC: 15:45:30 in Kolkata, 14:15:30 in Dubai, 05:15:30 in New York.
    vi.setSystemTime(new Date("2026-12-12T10:15:30Z"));
    desktop();
  });
  afterEach(() => {
    vi.useRealTimers();
    vi.unstubAllGlobals();
  });

  it("uses the company's time zone and 24-hour clock, not Kolkata by default", () => {
    const { container } = render(
      <Clock
        settings={{
          timeZone: "Asia/Dubai",
          timeFormat: "24h",
          dateFormat: "YYYY-MM-DD",
          showDate: false,
        }}
      />,
    );
    act(() => void vi.advanceTimersByTime(1000));
    expect(container.querySelector(".app-clock__time")?.textContent).toBe("14:15:31");
    expect(container.querySelector(".app-clock__date")).toBeNull();
  });

  it("shows the date in the company's format when switched on", () => {
    const { container } = render(
      <Clock
        settings={{
          timeZone: "America/New_York",
          timeFormat: "12h",
          dateFormat: "DD/MM/YYYY",
          showDate: true,
        }}
      />,
    );
    act(() => void vi.advanceTimersByTime(1000));
    expect(container.querySelector(".app-clock__time")?.textContent).toBe("5:15:31 AM");
    expect(container.querySelector(".app-clock__date")?.textContent).toBe("12/12/2026");
  });

  it("renders nothing on phones (recorded exception, answer 7)", () => {
    vi.stubGlobal(
      "matchMedia",
      vi.fn().mockImplementation(() => ({
        matches: false,
        addEventListener: () => {},
        removeEventListener: () => {},
      })),
    );
    const { container } = render(<Clock />);
    expect(container.querySelector(".app-clock")).toBeNull();
  });
});
