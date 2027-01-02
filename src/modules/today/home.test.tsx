import { describe, expect, it, vi } from "vitest";
import { act, fireEvent, render, screen, within } from "@testing-library/react";
import { TodayBoard, type HomeExtras } from "./components/TodayBoard";
import {
  NO_PANELS,
  fieldPeople,
  initials,
  isHomeJobDelayed,
  onTimePercent,
  sparkPath,
  zonedDayStart,
  type HomeJob,
  type HomePanels,
  type OutNowJob,
  type TodayBoard as Board,
} from "./model";
import type { BoardJob } from "@/modules/jobs/model";

vi.mock("next/navigation", () => ({ useRouter: () => ({ push: vi.fn(), refresh: vi.fn() }) }));
vi.mock("./components/OutNowMap", () => ({ OutNowMap: () => <div data-testid="map" /> }));

const id = (n: number) => `00000000-0000-4000-8000-${String(n).padStart(12, "0")}`;
const NOW = "2026-11-23T10:45:00Z";

const homeJob = (over: Partial<HomeJob> = {}): HomeJob => ({
  id: id(1),
  job_number: "PD-000001",
  workspace_id: id(70),
  workspace_name: "Pharmacy delivery",
  stage_name: "Packing",
  customer_name: "Anita Joseph",
  is_number_pending: false,
  is_pending_lead: false,
  entered_at: "2026-11-23T09:00:00Z",
  delay_started_at: "2026-11-23T10:00:00Z",
  delay_limit_minutes: 30,
  ...over,
});

const outJob = (n: number, person: string | null, over: Partial<OutNowJob> = {}): OutNowJob => ({
  id: id(n),
  job_number: `PD-00000${n}`,
  branch_id: id(90),
  branch_name: "Main clinic",
  workspace_id: id(70),
  workspace_name: "Pharmacy delivery",
  stage_name: "Out for delivery",
  customer_name: "Anita",
  is_number_pending: false,
  person_name: person,
  entered_at: "2026-11-23T09:45:00Z",
  stage_changed_at: "2026-11-23T10:15:00Z",
  started_at: "2026-11-23T10:15:00Z",
  point: { latitude: 11.25, longitude: 75.78, recorded_at: "2026-11-23T10:44:30Z" },
  ...over,
});

const leadJob = (n: number, over: Partial<BoardJob> = {}): BoardJob => ({
  id: id(n),
  job_number: `PD-00010${n}`,
  branch_id: id(90),
  stage_id: null,
  is_pending_lead: true,
  is_number_pending: false,
  is_deferred: false,
  call_back_on: null,
  trip_id: null,
  cancel_requested: false,
  needs_text: "Lipid profile",
  requested_on: "2026-11-23",
  requested_window: null,
  order_source: "phone",
  entered_at: "2026-11-23T10:40:00Z",
  stage_changed_at: "2026-11-23T10:40:00Z",
  customer_name: `Caller ${n}`,
  holder_name: null,
  customer_mobile: "9847012345",
  location_kind: "none",
  has_location_link: false,
  assigned_name: null,
  ...over,
});

const board: Board = {
  server_time: NOW,
  today: "2026-11-23",
  time_zone: "Asia/Kolkata",
  currency: "INR",
  branches: [{ id: id(90), name: "Main clinic" }],
  can: {
    stages: true,
    pending: true,
    out_now: true,
    sales: false,
    cash: true,
    verification: false,
    ratings: false,
  },
  stages: null,
  pending: {
    count: 1,
    oldest_at: "2026-11-23T10:40:00Z",
    newest_at: "2026-11-23T10:40:00Z",
    workspaces: [
      {
        workspace_id: id(70),
        name: "Pharmacy delivery",
        count: 1,
        oldest_at: "2026-11-23T10:40:00Z",
      },
    ],
  },
  out_now: [outJob(1, "Ravi Kumar"), outJob(2, "Ravi Kumar"), outJob(3, "Meera")],
  sales: null,
  cash: {
    total: 2200,
    overdue: 500,
    staff_count: 2,
    staff: [
      {
        staff_id: id(10),
        name: "Ravi Kumar",
        branch_name: "Main",
        cash_in_hand: 1700,
        overdue: 500,
      },
    ],
    drivers_pending: 0,
  },
  verification: null,
  ratings: null,
};

const panels: HomePanels = {
  workspaces: [
    { id: id(70), name: "Pharmacy delivery", open: 4, delayed: 1 },
    { id: id(71), name: "Lab collection", open: 6, delayed: 0 },
  ],
  leads: [{ job: leadJob(5), workspace_id: id(70), workspace_name: "Pharmacy delivery" }],
  delayed: [homeJob()],
  autoCancelAt: "03:00:00",
  countryCode: "+91",
  orders: [5, 6, 4, 7, 8, 6, 9, 12].map((count, i) => ({
    day: `2026-11-${String(16 + i).padStart(2, "0")}`,
    count,
  })),
  announcements: [
    {
      id: id(80),
      title: "Fasting samples before 9 AM",
      showFrom: "2026-11-23T03:40:00Z",
      isRead: false,
    },
  ],
};

const extras = (over: Partial<HomeExtras> = {}): HomeExtras => ({
  panels,
  refresh: vi.fn(async () => ({ board, panels })),
  lead: {
    canConfirm: true,
    canCancel: true,
    categories: [],
    actions: {
      confirm: vi.fn(async () => ({ ok: true as const, data: undefined })),
      cancel: vi.fn(),
      setLocation: vi.fn(),
    },
  },
  ...over,
});

const show = (home?: HomeExtras, b: Board = board) =>
  render(
    <TodayBoard initialBoard={b} branchId={null} refresh={vi.fn(async () => b)} home={home} />,
  );

describe("home panel rules", () => {
  it("finds where a day starts in the company's time zone", () => {
    expect(zonedDayStart("2026-11-23", "Asia/Kolkata").toISOString()).toBe(
      "2026-11-22T18:30:00.000Z",
    );
    expect(zonedDayStart("2026-03-08", "America/New_York").toISOString()).toBe(
      "2026-03-08T05:00:00.000Z",
    );
    expect(zonedDayStart("2026-11-23", "UTC").toISOString()).toBe("2026-11-23T00:00:00.000Z");
  });

  it("calls an order delayed once its clock passes its limit, never a pending lead", () => {
    const at = Date.parse(NOW);
    expect(isHomeJobDelayed(homeJob(), at)).toBe(true);
    expect(isHomeJobDelayed(homeJob({ delay_limit_minutes: 60 }), at)).toBe(false);
    expect(isHomeJobDelayed(homeJob({ delay_started_at: null }), at)).toBe(false);
    expect(isHomeJobDelayed(homeJob({ is_pending_lead: true }), at)).toBe(false);
  });

  it("works out the on-time share of open orders", () => {
    expect(onTimePercent([{ id: "a", name: "A", open: 8, delayed: 1 }])).toBe(87.5);
    expect(onTimePercent([{ id: "a", name: "A", open: 0, delayed: 0 }])).toBeNull();
  });

  it("lists field staff once each, busiest first, live when any of their points is fresh", () => {
    const people = fieldPeople(
      [outJob(1, "Meera", { point: null }), outJob(2, "Ravi"), outJob(3, "Ravi"), outJob(4, null)],
      Date.parse(NOW),
    );
    expect(people.map((p) => [p.name, p.jobs, p.isLastSeen])).toEqual([
      ["Ravi", 2, false],
      ["Meera", 1, true],
    ]);
  });

  it("makes initials and a trend line", () => {
    expect(initials("Anita Joseph")).toBe("AJ");
    expect(initials("ravi")).toBe("R");
    expect(sparkPath([1])).toBe("");
    expect(sparkPath([0, 10])).toBe("M0.0 27.0 L120.0 5.0");
  });
});

describe("home page panels", () => {
  it("shows every panel of the approved layout with the person's own figures", async () => {
    show(extras());
    const leads = screen.getByRole("heading", { name: "Pending leads" }).closest("section")!;
    expect(await within(leads).findByText("Caller 5")).toBeTruthy();
    expect(within(leads).getByText("Pharmacy delivery")).toBeTruthy();
    expect(within(leads).getByText(/auto-cancel at 3:00 AM/)).toBeTruthy();

    const delayed = screen.getByRole("heading", { name: "Delayed now" }).closest("section")!;
    expect(within(delayed).getByText("Anita Joseph")).toBeTruthy();
    expect(within(delayed).getByText("+15 min")).toBeTruthy();
    expect(within(delayed).getByText("limit 30 min")).toBeTruthy();

    expect(screen.getByText("Orders today")).toBeTruthy();
    expect(screen.getByText("+7 vs last Monday")).toBeTruthy();
    expect(screen.getByText("90")).toBeTruthy(); // 9 of 10 open orders on time
    expect(screen.getByText("₹500.00 overdue for handover")).toBeTruthy();

    const ws = screen.getByRole("heading", { name: "Workspaces" }).closest("section")!;
    expect(within(ws).getByText("1 late")).toBeTruthy();
    // Out now holds who is out (the separate field staff list said the same, DL-3012).
    expect(screen.queryByRole("heading", { name: "Field staff now" })).toBeNull();
    const out = screen.getByRole("heading", { name: "Out now" }).closest("section")!;
    expect(within(out).getByRole("link", { name: "Daily job sheet" })).toBeTruthy();
    const ann = screen.getByRole("heading", { name: "Announcements" }).closest("section")!;
    expect(within(ann).getByText("Fasting samples before 9 AM")).toBeTruthy();
    expect(within(ann).getByText("New")).toBeTruthy();
  });

  it("leaves out every panel the person may not see, and keeps the old lead summary for them", () => {
    show(extras({ panels: NO_PANELS }), { ...board, out_now: null, cash: null });
    expect(screen.queryByRole("heading", { name: "Delayed now" })).toBeNull();
    expect(screen.queryByRole("heading", { name: "Workspaces" })).toBeNull();
    expect(screen.queryByRole("heading", { name: "Field staff now" })).toBeNull();
    expect(screen.queryByText("Orders today")).toBeNull();
    // Leads waiting but no workspace board: the Today board's per-workspace summary still shows.
    expect(screen.getByText("Confirm now")).toBeTruthy();
  });

  it("confirms a lead from the home page with the workspace home's own action", async () => {
    const home = extras();
    show(home);
    const accept = await screen.findByRole("button", { name: "Accept order" });
    await act(async () => {
      fireEvent.click(accept);
    });
    expect(home.lead.actions.confirm).toHaveBeenCalledWith(id(5), expect.any(String));
    expect(home.refresh).toHaveBeenCalled();
  });

  it("shows no confirm button to someone who may not move orders", async () => {
    show(extras({ lead: { ...extras().lead, canConfirm: false, canCancel: false } }));
    expect(await screen.findByText("Caller 5")).toBeTruthy();
    expect(screen.queryByRole("button", { name: "Accept order" })).toBeNull();
  });
});

describe("the morning briefing's card", () => {
  const morning = (over: object) => ({
    day: "2026-11-23",
    today: "2026-11-23",
    is_on: true,
    at: "08:00",
    not_closed: [{ branch_id: "p1", branch_name: "North", can_close: true, days: ["2026-11-21"] }],
    branches: [{ id: "p1", name: "North", completed: 4, late: 0, cancelled: 0, planned: 6 }],
    ...over,
  });

  it("follows the board's own refresh, so a day closed since is no longer named", async () => {
    const refresh = vi.fn(async () => ({ board, panels, briefing: morning({ not_closed: [] }) }));
    show(extras({ briefing: morning({}), refresh }));
    expect(screen.getByText("Day not closed: North")).toBeTruthy();
    await act(async () => {
      fireEvent.click(screen.getByRole("button", { name: "Reload board" }));
    });
    expect(screen.queryByText("Day not closed: North")).toBeNull();
    expect(screen.getByText(/4 finished/)).toBeTruthy();
  });

  it("is not there for someone without a briefing", () => {
    show(extras());
    expect(screen.queryByRole("heading", { name: "Morning briefing" })).toBeNull();
  });
});
