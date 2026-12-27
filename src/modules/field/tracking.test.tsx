import { cleanup, render, screen } from "@testing-library/react";
import { afterEach, describe, expect, it, vi } from "vitest";
import { TrackingView } from "./components/TrackingView";
import type { TrackingData } from "./model";

vi.mock("./components/LiveMap", () => ({ LiveMap: () => null }));
afterEach(cleanup);

const live = (over: Partial<TrackingData> = {}): TrackingData => ({
  state: "live",
  branch: "Main",
  job_number: "LS-000001",
  point: { latitude: 9.95, longitude: 76.27, recorded_at: "2026-12-25T10:05:00Z" },
  ...over,
});

describe("customer's tracking page", () => {
  it("prints the time on the branch's clock, not the phone's (DL-5415)", () => {
    const view = render(
      <TrackingView code="x" initial={live({ time_zone: "Asia/Kolkata", time_format: "12h" })} />,
    );
    expect(screen.getByText(/3:35 PM/)).toBeTruthy();
    view.unmount();
    render(
      <TrackingView code="x" initial={live({ time_zone: "Asia/Dubai", time_format: "24h" })} />,
    );
    expect(screen.getByText(/14:05/)).toBeTruthy();
  });

  it("says that the circle is an area when only the PIN code is known (DL-6218)", () => {
    const words = /area of your PIN code, not your exact address/;
    const at = { latitude: 9.96, longitude: 76.24 };
    const view = render(
      <TrackingView code="x" initial={live({ destination: { ...at, is_area: true } })} />,
    );
    expect(screen.getByText(words)).toBeTruthy();
    view.unmount();
    render(<TrackingView code="x" initial={live({ destination: { ...at, is_area: false } })} />);
    expect(screen.queryByText(words)).toBeNull();
  });
});
