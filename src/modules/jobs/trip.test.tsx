// @vitest-environment jsdom
import { cleanup, render, screen, within } from "@testing-library/react";
import { afterEach, describe, expect, it } from "vitest";
import { setBrowserPhoneMask } from "@/core/phone/mask";
import { TripScreen } from "./components/TripScreen";
import { heldUpBy, tripDispatchFrom, type TripOrder, type TripSheet } from "./trip";

afterEach(cleanup);

const order = (over: Partial<TripOrder>): TripOrder => ({
  id: "o1",
  job_number: "PD-000001",
  workspace_name: "Deliveries",
  stage_name: "New",
  stage_tag: "new",
  state: "ready",
  is_pending_lead: false,
  is_deferred: false,
  call_back_on: null,
  is_cancel_requested: false,
  is_cancelled: false,
  is_completed: false,
  needs_text: "Two boxes",
  requested_on: "2026-12-26",
  requested_window: "10 to 11",
  dispatched_at: null,
  transport: null,
  people: [],
  driver: null,
  ...over,
});
const trip = (over: Partial<TripSheet> = {}): TripSheet => ({
  id: "t1",
  branch_id: "b1",
  branch_name: "Main Branch",
  created_at: "2026-12-26T04:00:00Z",
  closed_at: null,
  customer: { id: "c1", name: "Asha Example", mobile: "+919811100091" },
  address: { id: "a1", address_text: "8 Sample Road", pin_code: "682020", landmark: null },
  can_dispatch: true,
  orders: [
    order({ state: "details" }),
    order({
      id: "o2",
      job_number: "LS-000001",
      workspace_name: "Visits",
      people: ["Anu", "Benny"],
    }),
  ],
  bill: {
    job_id: "o1",
    invoice: 350.5,
    delivery_fee: 40,
    grand_total: 390.5,
    paid: 100,
    balance_due: 290.5,
  },
  ...over,
});

describe("sending out a trip", () => {
  it("starts with an order that is ready, and falls back to one that needs something first", () => {
    expect(tripDispatchFrom(trip())).toBe("o2");
    expect(tripDispatchFrom(trip({ orders: [order({ state: "verify" })] }))).toBe("o1");
  });
  it("offers nothing when every order has left, stays or is done, or without the right", () => {
    for (const state of ["out", "stays", "ended"] as const)
      expect(tripDispatchFrom(trip({ orders: [order({ state })] }))).toBeNull();
    expect(tripDispatchFrom(trip({ can_dispatch: false }))).toBeNull();
  });
  it("reads which order held it up, and nothing that is not an order", () => {
    const id = "d1e00000-0000-4000-8000-000000000002";
    const details = (o: unknown) => JSON.stringify({ trip_order: o });
    expect(heldUpBy({ details: details({ id, job_number: "PD-000002" }) })).toEqual({
      id,
      number: "PD-000002",
    });
    expect(heldUpBy({ details: details({ id: "../x", job_number: "PD-000002" }) })).toBeNull();
    expect(heldUpBy({ details: details({ id, job_number: "<b>" }) })).toBeNull();
    expect(heldUpBy({ details: '{"trip_order"' })).toBeNull();
    expect(heldUpBy({ details: "[]" })).toBeNull();
    expect(heldUpBy(null)).toBeNull();
  });
});

describe("the trip's page", () => {
  it("lists each order with who goes, and one total", () => {
    render(<TripScreen trip={trip()} currency="INR" />);
    const rows = within(screen.getByTestId("trip-orders")).getAllByRole("listitem");
    expect(rows).toHaveLength(2);
    expect(rows[0]!.textContent).toContain("Details to fill");
    expect(rows[0]!.textContent).toContain("Nobody assigned yet");
    expect(rows[1]!.textContent).toContain("Anu, Benny");
    expect(screen.getByText(/390\.50/)).toBeTruthy();
    expect(screen.getByText(/290\.50/)).toBeTruthy();
    expect(screen.getByRole("link", { name: "Dispatch the trip" }).getAttribute("href")).toBe(
      "/jobs/o2/dispatch",
    );
  });
  it("hides the number when the company hides numbers on screen, and still calls it in full", () => {
    setBrowserPhoneMask(true);
    try {
      const { container } = render(<TripScreen trip={trip()} currency="INR" />);
      const call = container.querySelector('a[href^="tel:"]')!;
      expect(call.textContent).toMatch(/^•••• \d{4}$/);
      expect(call.getAttribute("href")).toMatch(/^tel:\+\d{11,}$/);
    } finally {
      setBrowserPhoneMask(false);
    }
  });

  it("shows no total to someone who may not see money, and no button without the right", () => {
    render(<TripScreen trip={trip({ bill: null, can_dispatch: false })} currency="INR" />);
    expect(screen.queryByText("Total for the trip")).toBeNull();
    expect(screen.queryByRole("link", { name: "Dispatch the trip" })).toBeNull();
  });
});
