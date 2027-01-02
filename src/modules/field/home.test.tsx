import { expect, it } from "vitest";
import { fireEvent, render, screen } from "@testing-library/react";
import { FieldHome } from "./components/FieldHome";
import type { FieldHomeData } from "./model";

// A job card's name holds the words on it, so a person who speaks to the phone or listens to it
// gets the same card (accessibility check "label in name").
it("names each job card with the words people see on it", () => {
  const data = {
    server_time: "2026-11-23T10:00:00Z",
    upcoming: [
      {
        id: "j1",
        job_number: "PD-000007",
        workspace: "Delivery",
        stage_tag: "dispatched",
        stage_name: "Sent out",
        requested_on: "2026-11-23",
        requested_window: null,
        customer_name: "Asha",
        address_text: "12 Lake Road",
        landmark: null,
        latitude: null,
        longitude: null,
        is_dispatched: true,
        entered_at: "2026-11-23T09:00:00Z",
        stage_changed_at: "2026-11-23T09:30:00Z",
      },
    ],
    completed_today: [],
  } as unknown as FieldHomeData;
  render(<FieldHome data={data} />);
  const card = screen.getByRole("link", { name: /^Open job PD-000007/ });
  expect(card.getAttribute("href")).toBe("/field/jobs/j1");
  expect(screen.getByRole("link", { name: /PD-000007.*Asha.*12 Lake Road/ })).toBe(card);
});

// DL-6219: a phone's map drops the stops it cannot take without a word, so a long route is in parts.
it("offers a long route in parts, says which stop a card is, and which job is not on it", () => {
  const card = (n: number, over = {}) => ({
    id: `j${n}`,
    job_number: `PD-${n}`,
    workspace: "Delivery",
    stage_tag: "dispatched",
    stage_name: "Sent out",
    requested_on: "2026-11-23",
    customer_name: "Asha",
    address_text: `${n} Lake Road`,
    latitude: 9 + n / 100,
    longitude: 76,
    is_dispatched: true,
    entered_at: "2026-11-23T09:00:00Z",
    stage_changed_at: "2026-11-23T09:30:00Z",
    ...over,
  });
  const home = (upcoming: unknown[]) =>
    ({
      server_time: "2026-11-23T10:00:00Z",
      upcoming,
      completed_today: [],
    }) as unknown as FieldHomeData;
  const none = card(9, { address_text: null, latitude: null, longitude: null });
  const view = render(<FieldHome data={home([1, 2, 3, 4, 5].map((n) => card(n)))} />);
  expect(screen.getByRole("link", { name: "Open route: Stops 1 to 4" })).toBeTruthy();
  expect(screen.getByRole("link", { name: "Stop 5" }).getAttribute("href")).toContain("9.05");
  expect(screen.getByRole("link", { name: /PD-3.*Stop 3/ })).toBeTruthy();
  view.unmount();
  render(<FieldHome data={home([card(1), none])} />);
  expect(screen.getByRole("link", { name: "Open route in maps" })).toBeTruthy();
  expect(screen.getByRole("link", { name: /PD-9.*Not on the route/ })).toBeTruthy();
  expect(screen.queryByText("Stop 1")).toBeNull();
});

it("leads to My earnings only for a person who may see them (DL-6239)", () => {
  const data = {
    server_time: "2026-11-23T10:00:00Z",
    upcoming: [],
    completed_today: [],
  } as unknown as FieldHomeData;
  const { rerender } = render(<FieldHome data={data} />);
  fireEvent.click(screen.getByRole("tab", { name: /Cash/ }));
  expect(screen.queryByRole("link", { name: "My earnings" })).toBeNull();
  rerender(<FieldHome data={data} earnings />);
  expect(screen.getByRole("link", { name: "My earnings" }).getAttribute("href")).toBe(
    "/field/earnings",
  );
});
