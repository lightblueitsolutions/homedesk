import { render, waitFor } from "@testing-library/react";
import { beforeEach, describe, expect, it, vi } from "vitest";

// Every staff map counts one load for the company (Phase 1 section 8.4), so that the number the
// console shows is not too low. The map library is replaced: only the count matters here.
const count = vi.hoisted(() => vi.fn(() => Promise.resolve()));
vi.mock("./count-load", () => ({ countMapLoad: count }));
vi.mock("leaflet", () => {
  const chain: unknown = new Proxy(() => chain, {
    get: (_t, key) => (key === "then" ? undefined : key === "getZoom" ? () => 12 : chain),
    apply: () => chain,
  });
  return { default: chain };
});

import { PointMap } from "@/modules/locate/components/PointMap";
import { OutNowMap } from "@/modules/today/components/OutNowMap";

const pin = { id: "a", latitude: 9.9, longitude: 76.2, title: "AB-1", isLastSeen: false };

describe("a staff map counts one load", () => {
  beforeEach(() => count.mockClear());

  it("the first entry and order location map, once, however often it redraws", async () => {
    const { rerender } = render(<PointMap point={null} label="Map" />);
    await waitFor(() => expect(count).toHaveBeenCalledTimes(1));
    rerender(<PointMap point={{ latitude: 9.9, longitude: 76.2 }} label="Map" />);
    expect(count).toHaveBeenCalledTimes(1);
  });

  it("the Today map, once, and a failed count never breaks the map", async () => {
    count.mockRejectedValueOnce(new Error("offline"));
    const { rerender, getByRole } = render(<OutNowMap pins={[pin]} />);
    await waitFor(() => expect(count).toHaveBeenCalledTimes(1));
    rerender(<OutNowMap pins={[{ ...pin, latitude: 10 }]} />);
    expect(count).toHaveBeenCalledTimes(1);
    expect(getByRole("region")).toBeTruthy();
  });
});
