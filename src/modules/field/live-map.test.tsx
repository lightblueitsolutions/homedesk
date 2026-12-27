import { cleanup, render, waitFor } from "@testing-library/react";
import { afterEach, beforeEach, expect, it, vi } from "vitest";
import { LiveMap } from "./components/LiveMap";

const marker = vi.fn();
const circle = vi.fn();
const fitBounds = vi.fn();
const setView = vi.fn();
vi.mock("leaflet", () => {
  const shape = { addTo: () => shape, remove: vi.fn(), setLatLng: vi.fn() };
  const area = {
    addTo: () => area,
    remove: vi.fn(),
    getBounds: () => ({ extend: (p: unknown) => fitBounds("with", p) }),
  };
  const map = {
    setView: (...a: unknown[]) => (setView(...a), map),
    fitBounds,
    getZoom: () => 4,
    remove: vi.fn(),
  };
  return {
    default: {
      map: () => map,
      tileLayer: () => shape,
      divIcon: (o: { html: string }) => o,
      marker: (at: unknown, o: { icon: { html: string } }) => (marker(at, o.icon.html), shape),
      circle: (at: unknown) => (circle(at), area),
      latLngBounds: (p: unknown) => p,
    },
  };
});
beforeEach(() => vi.clearAllMocks());
afterEach(cleanup);

const at = { latitude: 9.96, longitude: 76.24 };
const driver = { latitude: 9.9, longitude: 76.2 };

it("draws an area, and no pin on its middle, when only the PIN code is known (DL-6218)", async () => {
  render(<LiveMap driver={driver} destination={{ ...at, is_area: true }} label="map" />);
  await waitFor(() => expect(circle).toHaveBeenCalledWith([9.96, 76.24]));
  expect(marker.mock.calls.map((c) => c[1]).join()).not.toContain("field-pin--dest");
  expect(fitBounds).toHaveBeenCalledWith("with", [9.9, 76.2]);
});

it("puts a pin on an exact place", async () => {
  render(<LiveMap driver={driver} destination={{ ...at, is_area: false }} label="map" />);
  await waitFor(() => expect(marker).toHaveBeenCalledTimes(2));
  expect(marker.mock.calls[0]).toEqual([[9.96, 76.24], expect.stringContaining("field-pin--dest")]);
  expect(circle).not.toHaveBeenCalled();
});
