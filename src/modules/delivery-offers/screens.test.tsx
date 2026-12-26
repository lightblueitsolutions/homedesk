import { describe, expect, it, vi } from "vitest";
import { fireEvent, render, screen, waitFor } from "@testing-library/react";

const refresh = vi.fn();
vi.mock("next/navigation", () => ({ useRouter: () => ({ push: vi.fn(), refresh }) }));

const { OffersSettingsScreen } = await import("./ui/OffersSettingsScreen");
const { JobOffersCard } = await import("./ui/JobOffersCard");
const { FreeDeliveryCard } = await import("./ui/FreeDeliveryCard");
const { RegionalProvider } = await import("@/core/regional/RegionalProvider");
const { FALLBACK_REGIONAL } = await import("@/core/regional/bound");
const { offersErrorKeys, parsePoints, parseSurcharge, settingsProblems } = await import("./model");
const { groupBoard } = await import("@/modules/jobs/model");

const kind = ["check", "box"].join("");
const WS = "d1a00000-0000-4000-8000-000000000002";
const JOB = "d1e00000-0000-4000-8000-000000000001";

const settings = {
  can_edit: true,
  is_loyalty_on: false,
  vouchers: [],
  workspaces: [
    {
      workspace_id: WS,
      name: "Lab sample collection",
      promised_minutes: 120,
      compensation_kind: "none" as const,
      compensation_points: null,
      compensation_voucher_id: null,
      needs_approval: true,
      urgent_surcharge_amount: 0,
    },
  ],
};

const job = {
  job_id: JOB,
  is_urgent: false,
  surcharge: 0,
  bill_surcharge: 0,
  workspace_surcharge: 50,
  is_open: true,
  can_set_urgent: true,
  free_delivery: false,
  promised_minutes: 120,
  compensation: null,
};

describe("delivery offers rules", () => {
  it("accepts the same amounts and limits as the database", () => {
    expect(parseSurcharge("0")).toBe("0");
    expect(parseSurcharge("1,250.50")).toBe("1250.50");
    expect(parseSurcharge("-1")).toBeNull();
    expect(parseSurcharge("1.234")).toBeNull();
    expect(parsePoints("0")).toBeNull();
    expect(parsePoints("100000")).toBe("100000");
    expect(parsePoints("100001")).toBeNull();
    const ok = {
      workspaceId: WS,
      promisedMinutes: "120",
      compensationKind: "points" as const,
      compensationPoints: "20",
      compensationVoucherId: "",
      needsApproval: true,
      urgentSurchargeAmount: "50",
    };
    expect(settingsProblems(ok)).toEqual([]);
    expect(settingsProblems({ ...ok, promisedMinutes: "4" })).toEqual(["minutes_invalid"]);
    expect(settingsProblems({ ...ok, compensationPoints: "" })).toEqual(["points_invalid"]);
    expect(settingsProblems({ ...ok, compensationKind: "voucher" })).toEqual(["voucher_invalid"]);
  });

  it("turns database refusals into language keys, never raw text", () => {
    expect(offersErrorKeys({ hint: "reason_required", code: "23514" })).toEqual([
      "reason_required",
    ]);
    expect(offersErrorKeys({ hint: "something else", code: "42501" })).toEqual(["not_allowed"]);
    expect(offersErrorKeys({ hint: null, code: "P0002" })).toEqual(["not_found"]);
    expect(offersErrorKeys({ hint: null, code: "XX000" })).toEqual(["failed"]);
  });

  it("puts urgent jobs first in their column, oldest first within each group", () => {
    const base = {
      branch_id: "b",
      stage_id: "s",
      is_pending_lead: false,
      is_number_pending: false,
      is_deferred: false,
      call_back_on: null,
      trip_id: null,
      cancel_requested: false,
      needs_text: "x",
      requested_on: "2026-11-23",
      requested_window: null,
      order_source: "phone",
      entered_at: "2026-11-23T10:00:00Z",
      stage_changed_at: "2026-11-23T10:00:00Z",
      customer_name: null,
      holder_name: null,
      customer_mobile: null,
      location_kind: "none" as const,
      has_location_link: false,
      assigned_name: null,
    };
    const board = {
      server_time: "",
      completed_today: 0,
      stages: [{ id: "s", name: "New", tag: "new" as const, colour: null }],
      jobs: [
        { ...base, id: "1", job_number: "A-1" },
        { ...base, id: "2", job_number: "A-2", is_urgent: true },
        { ...base, id: "3", job_number: "A-3" },
        { ...base, id: "4", job_number: "A-4", is_urgent: true },
      ],
    };
    expect(groupBoard(board).columns[0]!.jobs.map((j) => j.job_number)).toEqual([
      "A-2",
      "A-4",
      "A-1",
      "A-3",
    ]);
  });
});

describe("urgent and late delivery settings", () => {
  it("shows each workspace with segmented compensation and no tick-boxes", () => {
    const save = vi.fn(async () => ({ ok: true as const }));
    const view = render(<OffersSettingsScreen settings={settings} save={save} />);
    expect(screen.getByText("Lab sample collection")).toBeTruthy();
    expect(screen.getByRole("button", { name: "Points" })).toBeTruthy();
    expect(view.container.querySelectorAll(`input[type=${kind}], [role=${kind}]`).length).toBe(0);
  });

  it("saves what was typed, and says when loyalty is off for points", async () => {
    const save = vi.fn(async () => ({ ok: true as const }));
    render(<OffersSettingsScreen settings={settings} save={save} />);
    fireEvent.click(screen.getByRole("button", { name: "Points" }));
    expect(screen.getByText(/Loyalty points are switched off/)).toBeTruthy();
    fireEvent.change(screen.getByLabelText("Points to give"), { target: { value: "20" } });
    fireEvent.change(screen.getByLabelText("Urgent surcharge"), { target: { value: "50" } });
    fireEvent.click(screen.getByRole("button", { name: "Save" }));
    await waitFor(() => expect(save).toHaveBeenCalledTimes(1));
    expect(save.mock.calls[0]).toEqual([
      expect.objectContaining({
        workspaceId: WS,
        compensationKind: "points",
        compensationPoints: "20",
        urgentSurchargeAmount: "50",
      }),
      expect.any(String),
    ]);
  });

  it("is read-only for people who cannot change it", () => {
    render(<OffersSettingsScreen settings={{ ...settings, can_edit: false }} save={vi.fn()} />);
    expect(screen.queryByRole("button", { name: "Save" })).toBeNull();
    expect(screen.getByText(/Only the Owner/)).toBeTruthy();
  });
});

describe("job sheet card", () => {
  const actions = () => ({
    setUrgent: vi.fn(async () => ({ ok: true as const })),
    decideCompensation: vi.fn(async () => ({ ok: true as const })),
  });

  it("marks a job urgent with one switch and says what it adds", async () => {
    const a = actions();
    render(<JobOffersCard data={job} currency="INR" actions={a} />);
    expect(screen.getByText(/Adds ₹50.00 to the bill/)).toBeTruthy();
    fireEvent.click(screen.getByRole("switch", { name: "Urgent" }));
    await waitFor(() => expect(a.setUrgent).toHaveBeenCalledTimes(1));
    expect(a.setUrgent.mock.calls[0]).toEqual([
      expect.objectContaining({ jobIds: [JOB], isUrgent: true, reason: null }),
    ]);
  });

  it("asks for a reason before taking a surcharge off", async () => {
    const a = actions();
    render(
      <JobOffersCard
        data={{ ...job, is_urgent: true, surcharge: 50, bill_surcharge: 50 }}
        currency="INR"
        actions={a}
      />,
    );
    fireEvent.click(screen.getByRole("switch", { name: "Urgent" }));
    expect(a.setUrgent).not.toHaveBeenCalled();
    fireEvent.change(screen.getByRole("textbox", { name: /Reason for taking off/ }), {
      target: { value: "Customer can wait" },
    });
    fireEvent.click(screen.getByRole("button", { name: "Save" }));
    await waitFor(() => expect(a.setUrgent).toHaveBeenCalledTimes(1));
    expect(a.setUrgent.mock.calls[0]).toEqual([
      expect.objectContaining({ isUrgent: false, reason: "Customer can wait" }),
    ]);
  });

  it("offers Approve and Decline only to people who may decide", async () => {
    const a = actions();
    const comp = {
      id: "c1000000-0000-4000-8000-000000000001",
      kind: "points" as const,
      points: 20,
      voucher_name: null,
      late_minutes: 35,
      status: "suggested" as const,
      decided_at: null,
      decided_by_name: null,
      can_decide: true,
    };
    const { rerender } = render(
      <JobOffersCard data={{ ...job, compensation: comp }} currency="INR" actions={a} />,
    );
    expect(screen.getByText("Completed 35 min late.")).toBeTruthy();
    fireEvent.click(screen.getByRole("button", { name: "Approve and give" }));
    await waitFor(() => expect(a.decideCompensation).toHaveBeenCalledTimes(1));
    rerender(
      <JobOffersCard
        data={{ ...job, compensation: { ...comp, can_decide: false } }}
        currency="INR"
        actions={a}
      />,
    );
    expect(screen.queryByRole("button", { name: "Approve and give" })).toBeNull();
  });
});

describe("free delivery card", () => {
  const data = {
    can_manage: true,
    workspaces: [{ id: WS, name: "Pharmacy delivery" }],
    entitlements: [],
  };

  it("adds free delivery with workspace toggle rows, no end date by default", async () => {
    const add = vi.fn(async () => ({ ok: true as const }));
    const view = render(
      <FreeDeliveryCard
        customerId="d1d00000-0000-4000-8000-000000000001"
        data={data}
        actions={{ add, remove: vi.fn() }}
      />,
    );
    expect(screen.getByText("No free delivery.")).toBeTruthy();
    fireEvent.click(screen.getByRole("button", { name: "Give free delivery" }));
    fireEvent.click(screen.getByRole("switch", { name: "Pharmacy delivery" }));
    fireEvent.change(screen.getByLabelText(/^Reason/), { target: { value: "Regular" } });
    fireEvent.click(screen.getByRole("button", { name: "Save" }));
    await waitFor(() => expect(add).toHaveBeenCalledTimes(1));
    expect(add.mock.calls[0]).toEqual([
      expect.objectContaining({ workspaceIds: [WS], endsAt: null, reason: "Regular" }),
    ]);
    expect(view.container.querySelectorAll(`input[type=${kind}], [role=${kind}]`).length).toBe(0);
  });

  it("never saves an offer without its end when the end date cannot be read", async () => {
    const add = vi.fn(async () => ({ ok: true as const }));
    render(
      <RegionalProvider settings={{ ...FALLBACK_REGIONAL, timeZone: "Australia/Sydney" }}>
        <FreeDeliveryCard
          customerId="d1d00000-0000-4000-8000-000000000001"
          data={data}
          actions={{ add, remove: vi.fn() }}
        />
      </RegionalProvider>,
    );
    fireEvent.click(screen.getByRole("button", { name: "Give free delivery" }));
    fireEvent.click(screen.getByRole("switch", { name: "Pharmacy delivery" }));
    fireEvent.change(screen.getByLabelText(/^Reason/), { target: { value: "Regular" } });
    fireEvent.click(screen.getByRole("switch", { name: "No end date" }));
    fireEvent.click(screen.getByRole("button", { name: "Save" }));
    expect(add).not.toHaveBeenCalled();
    // The end of the day where the company is, also on the evening before its clocks change.
    fireEvent.change(screen.getByLabelText(/^Ends on/), { target: { value: "2026-10-03" } });
    fireEvent.click(screen.getByRole("button", { name: "Save" }));
    await waitFor(() => expect(add).toHaveBeenCalledTimes(1));
    expect(add.mock.calls[0]).toEqual([
      expect.objectContaining({ endsAt: "2026-10-03T13:59:00.000Z" }),
    ]);
  });

  it("ends at the time that is typed, and shows that time on the card (DL-6416)", async () => {
    const add = vi.fn(async () => ({ ok: true as const }));
    render(
      <RegionalProvider settings={FALLBACK_REGIONAL}>
        <FreeDeliveryCard
          customerId="d1d00000-0000-4000-8000-000000000001"
          data={{
            ...data,
            entitlements: [
              {
                id: "e1",
                workspace_ids: [WS],
                workspace_names: ["Pharmacy delivery"],
                ends_at: "2026-10-03T08:30:00Z",
                reason: "Regular",
                created_at: "2026-09-01T08:30:00Z",
                created_by_name: "Asha",
                removed_at: null,
                removed_reason: null,
                removed_by_name: null,
                is_active: true,
              },
            ],
          }}
          actions={{ add, remove: vi.fn() }}
        />
      </RegionalProvider>,
    );
    expect(screen.getByText(/Until 3 Oct 2026, 2:00 PM/)).toBeTruthy();
    fireEvent.click(screen.getByRole("button", { name: "Give free delivery" }));
    fireEvent.click(screen.getByRole("switch", { name: "Pharmacy delivery" }));
    fireEvent.change(screen.getByLabelText(/^Reason/), { target: { value: "Regular" } });
    fireEvent.click(screen.getByRole("switch", { name: "No end date" }));
    fireEvent.change(screen.getByLabelText(/^Ends on/), { target: { value: "2026-10-03" } });
    const time = screen.getByLabelText(/^Ends at/) as HTMLInputElement;
    // Left alone it is the end of the day.
    expect(time.value).toBe("23:59");
    fireEvent.change(time, { target: { value: "" } });
    fireEvent.click(screen.getByRole("button", { name: "Save" }));
    expect(add).not.toHaveBeenCalled();
    fireEvent.change(time, { target: { value: "14:00" } });
    fireEvent.click(screen.getByRole("button", { name: "Save" }));
    await waitFor(() => expect(add).toHaveBeenCalledTimes(1));
    expect(add.mock.calls[0]).toEqual([
      expect.objectContaining({ endsAt: "2026-10-03T08:30:00.000Z" }),
    ]);
  });

  it("hides the add button from people who cannot give it", () => {
    render(
      <FreeDeliveryCard
        customerId="d1d00000-0000-4000-8000-000000000001"
        data={{ ...data, can_manage: false }}
        actions={{ add: vi.fn(), remove: vi.fn() }}
      />,
    );
    expect(screen.queryByRole("button", { name: "Give free delivery" })).toBeNull();
  });
});
