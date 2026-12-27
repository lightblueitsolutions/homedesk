import { act, render } from "@testing-library/react";
import { hydrateRoot } from "react-dom/client";
import { renderToString } from "react-dom/server";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { RegionalProvider } from "@/core/regional/RegionalProvider";
import { FALLBACK_REGIONAL } from "@/core/regional/bound";
import type { RegionalSettings } from "@/core/regional/formats";
import { Clock } from "./Clock";

// Standard 9.4 (DL-3400): the clock follows the company's time zone and formats, never the
// browser's, and shows the date only when the company switches it on.

const style = (
  timeZone: string,
  timeFormat: RegionalSettings["timeFormat"],
  dateFormat: RegionalSettings["dateFormat"],
): RegionalSettings => ({ ...FALLBACK_REGIONAL, timeZone, timeFormat, dateFormat });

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
      <RegionalProvider settings={style("Asia/Dubai", "24h", "YYYY-MM-DD")}>
        <Clock />
      </RegionalProvider>,
    );
    act(() => void vi.advanceTimersByTime(1000));
    expect(container.querySelector(".app-clock__time")?.textContent).toBe("14:15:31");
    expect(container.querySelector(".app-clock__date")).toBeNull();
  });

  it("shows the date in the company's format when switched on", () => {
    const { container } = render(
      <RegionalProvider settings={style("America/New_York", "12h", "DD/MM/YYYY")}>
        <Clock showDate />
      </RegionalProvider>,
    );
    act(() => void vi.advanceTimersByTime(1000));
    expect(container.querySelector(".app-clock__time")?.textContent).toBe("5:15:31 AM");
    expect(container.querySelector(".app-clock__date")?.textContent).toBe("12/12/2026");
  });

  it("keeps its place, unseen, until the time is known, so the buttons beside it stay put", async () => {
    const clock = (
      <RegionalProvider settings={style("Asia/Kolkata", "12h", "DD/MM/YYYY")}>
        <Clock showDate />
      </RegionalProvider>
    );
    const host = document.createElement("div");
    host.innerHTML = renderToString(clock);
    const box = host.querySelector(".app-clock")!;
    // As wide as the real thing: a whole date and a whole time, hidden by the style sheet.
    expect(box.getAttribute("data-waiting")).toBe("true");
    expect(box.querySelector(".app-clock__date")?.textContent).toMatch(/^\d\d\/\d\d\/\d{4}$/);
    expect(box.querySelector(".app-clock__time")?.textContent).toMatch(/^\d+:\d\d:\d\d [AP]M$/);
    const wrong = vi.fn();
    let root: ReturnType<typeof hydrateRoot>;
    await act(async () => {
      root = hydrateRoot(host, clock, { onRecoverableError: wrong });
    });
    expect(wrong).not.toHaveBeenCalled();
    expect(host.querySelector(".app-clock")).toBe(box);
    expect(box.hasAttribute("data-waiting")).toBe(false);
    expect(box.querySelector(".app-clock__time")?.textContent).toBe("3:45:30 PM");
    act(() => root.unmount());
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
