import { afterEach, describe, expect, it, vi } from "vitest";
import { act, fireEvent, render, screen } from "@testing-library/react";
import { DispatchPanel } from "./components/DispatchPanel";
import { Toaster, toast } from "@/core/ui/toast";
import type { DispatchOptions } from "./model";

vi.mock("next/navigation", () => ({ useRouter: () => ({ push: vi.fn(), refresh: vi.fn() }) }));

const id = (n: number) => `00000000-0000-4000-8000-${String(n).padStart(12, "0")}`;

const options = (): DispatchOptions => ({
  job: {
    id: id(1),
    job_number: "PD-000001",
    trip_id: null,
    stage_tag: null,
    is_open: true,
    transport_option_id: id(40),
    vehicle_id: null,
    driver_staff_id: null,
    external_driver_id: id(50),
    dispatched_at: null,
  },
  workspace: {
    name: "Pharmacy",
    type: "delivery",
    is_team_allowed: false,
    is_lead_worker_used: false,
    has_dispatched_stage: true,
  },
  team: [],
  staff: [],
  drivers: [],
  transport: [{ id: id(40), name: "External driver", needs_driver: false, is_external: true }],
  vehicles: [],
  external_drivers: [{ id: id(50), name: "Ravi", vehicle_number: "KL-01-1234" }],
  distance_km: null,
  link: { allowed: false, live: false },
  location: null,
  destination: null,
});

const limit = {
  limit: 5000,
  drivers: [
    { id: id(51), name: "Anu", pending: 100, is_over_limit: false },
    { id: id(50), name: "Ravi", pending: 6200, is_over_limit: true },
  ],
  overrides: [],
};

function refuseWith(error: string) {
  vi.stubGlobal(
    "fetch",
    vi.fn(async () => new Response(JSON.stringify({ error }), { status: 409 })),
  );
}

afterEach(() => vi.unstubAllGlobals());

describe("dispatch to an external driver above the cash limit", () => {
  it("offers a branch manager the allow step for the chosen driver, then asks to save again", async () => {
    refuseWith("driver_cash_limit");
    const overrideDriverLimit = vi.fn(async () => ({ ok: true as const, data: null }));
    render(<Toaster />);
    render(
      <DispatchPanel
        options={options()}
        countMap={async () => undefined}
        driverLimit={{ info: limit, currency: "INR", action: overrideDriverLimit }}
      />,
    );
    await act(async () => {
      fireEvent.click(screen.getByRole("button", { name: "Dispatch" }));
    });
    expect(screen.getByRole("alert").textContent).toMatch(/more cash than the company limit/);
    fireEvent.click(screen.getByRole("button", { name: "Allow a driver above the limit" }));
    // The driver chosen on this screen is picked in the dialog, not the first one listed.
    fireEvent.change(screen.getByLabelText(/Reason/), { target: { value: "Only driver free" } });
    await act(async () => {
      fireEvent.click(screen.getByRole("button", { name: "Allow driver" }));
    });
    expect(overrideDriverLimit).toHaveBeenCalledWith({
      jobId: id(1),
      driverId: id(50),
      reason: "Only driver free",
    });
    expect(screen.queryByRole("alert")).toBeNull();
    // The result floats over the page (section 25.2).
    expect(document.querySelector(".hd-toast")?.textContent).toMatch(/save again/i);
    act(() => toast.clear());
  });

  it("only explains the rule to someone who cannot allow it", async () => {
    refuseWith("driver_cash_limit");
    render(<DispatchPanel options={options()} countMap={async () => undefined} />);
    await act(async () => {
      fireEvent.click(screen.getByRole("button", { name: "Dispatch" }));
    });
    expect(screen.getByRole("alert").textContent).toMatch(/more cash than the company limit/);
    expect(screen.queryByRole("button", { name: "Allow a driver above the limit" })).toBeNull();
  });
});

describe("the lead worker of a team (P1B-016)", () => {
  const team = (): DispatchOptions => ({
    ...options(),
    workspace: { ...options().workspace, is_team_allowed: true, is_lead_worker_used: true },
    transport: [{ id: id(41), name: "Walk", needs_driver: false, is_external: false }],
    job: { ...options().job, transport_option_id: id(41), external_driver_id: null },
    staff: [
      { id: id(61), name: "Anu" },
      { id: id(62), name: "Binu" },
    ] as DispatchOptions["staff"],
    team: [
      { staff_id: id(61), role: "assigned", is_lead_worker: false },
      { staff_id: id(62), role: "accompanying", is_lead_worker: false },
    ] as DispatchOptions["team"],
  });
  const send = () =>
    vi.fn<typeof fetch>(async () => new Response(JSON.stringify({ ok: true }), { status: 200 }));
  const sentLead = (f: ReturnType<typeof send>) =>
    JSON.stringify(JSON.parse(String(f.mock.calls[0]?.[1]?.body))).match(
      /"leadWorkerId":("[^"]*"|null)/,
    )?.[1];

  it("is the assigned person until another is chosen", async () => {
    const f = send();
    vi.stubGlobal("fetch", f);
    render(<DispatchPanel options={team()} countMap={async () => undefined} />);
    expect((screen.getByLabelText(/Lead worker/) as HTMLSelectElement).value).toBe(id(61));
    await act(async () => {
      fireEvent.click(screen.getByRole("button", { name: "Dispatch" }));
    });
    expect(sentLead(f)).toBe(`"${id(61)}"`);
  });

  it("goes back to the assigned person when the chosen one leaves the team", async () => {
    const f = send();
    vi.stubGlobal("fetch", f);
    render(<DispatchPanel options={team()} countMap={async () => undefined} />);
    fireEvent.change(screen.getByLabelText(/Lead worker/), { target: { value: id(62) } });
    expect((screen.getByLabelText(/Lead worker/) as HTMLSelectElement).value).toBe(id(62));
    fireEvent.click(screen.getByRole("switch", { name: /Binu/ }));
    expect((screen.getByLabelText(/Lead worker/) as HTMLSelectElement).value).toBe(id(61));
  });
});
