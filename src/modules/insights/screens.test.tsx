import { describe, expect, it, vi } from "vitest";
import { act, fireEvent, render, screen, within } from "@testing-library/react";
import { DashboardScreen } from "./components/DashboardScreen";
import { DashboardAccessScreen } from "./components/DashboardAccessScreen";
import type { Dashboard, DashboardAccess, DashboardQuery } from "./model";
import { customerWords } from "@/modules/reports/model";
import { setBrowserWords, NEUTRAL_WORDS } from "@/core/i18n/words";

// This company calls a branch a "Location" (the standard's default word, standard 3.2).
setBrowserWords(NEUTRAL_WORDS);

const push = vi.fn();
vi.mock("next/navigation", () => ({ useRouter: () => ({ push, refresh: vi.fn() }) }));

const id = (n: number) => `00000000-0000-4000-8000-${String(n).padStart(12, "0")}`;
const fig = (sales: number, prev: number, orders = 2) => ({
  orders,
  completed: 1,
  cancelled: 0,
  sales,
  prev_orders: 1,
  prev_sales: prev,
});

const all: Dashboard = {
  server_time: "2026-11-23T10:45:00Z",
  from: "2026-11-23",
  day: "2026-11-23",
  previous_from: "2026-11-22",
  previous_day: "2026-11-22",
  today: "2026-11-23",
  time_zone: "Asia/Kolkata",
  currency: "INR",
  can_compare: true,
  branch_id: null,
  workspace_id: null,
  workspaces: [
    { id: id(10), name: "Pharmacy" },
    { id: id(11), name: "Lab" },
  ],
  more: null,
  branches: [
    { id: id(1), name: "Central Clinic", type_label: "Clinic" },
    { id: id(2), name: "North Centre", type_label: "Collection centre" },
  ],
  groups: [
    {
      type_label: "Clinic",
      totals: fig(450, 300),
      branches: [{ id: id(1), name: "Central Clinic", ...fig(450, 300) }],
      workspaces: [{ id: id(10), name: "Pharmacy", ...fig(450, 300) }],
    },
    {
      type_label: "Collection centre",
      totals: fig(120, 0),
      branches: [{ id: id(2), name: "North Centre", ...fig(120, 0) }],
      workspaces: [{ id: id(11), name: "Lab", ...fig(120, 0) }],
    },
  ],
};

const none: DashboardQuery = { from: null, to: null, branchId: null, workspaceId: null };
const words = customerWords("Client", "Clients");

const one: Dashboard = {
  ...all,
  can_compare: false,
  branch_id: id(1),
  groups: [all.groups[0]!],
  services: [
    {
      id: id(20),
      job_number: "PD-920001",
      workspace_name: "Pharmacy",
      stage_name: "Completed",
      stage_tag: "completed",
      status: "completed",
      requested_window: "10 to 12",
      sales: 450,
    },
    {
      id: id(21),
      job_number: "PD-920002",
      workspace_name: "Pharmacy",
      stage_name: "New",
      stage_tag: "new",
      status: "open",
      requested_window: null,
      sales: null,
    },
  ],
  services_truncated: false,
};

describe("dashboard", () => {
  it("shows all locations, one group per branch type, with the change against the day before", () => {
    render(<DashboardScreen initial={all} refresh={vi.fn()} words={words} />);
    expect(screen.getByRole("heading", { name: "All Clinic locations" })).toBeTruthy();
    expect(screen.getByRole("heading", { name: "All Collection centre locations" })).toBeTruthy();
    expect(screen.getAllByText("+50% vs day before").length).toBeGreaterThan(0);
    // Nothing the day before: the change is shown as an amount, not a percent.
    expect(screen.getAllByText(/vs day before \(nothing the day before\)/).length).toBeGreaterThan(
      0,
    );
    expect(screen.getByRole("option", { name: "All locations" })).toBeTruthy();
    expect(screen.queryByText("Services of the day")).toBeNull();
  });

  // A new location or day re-reads the figures in place and the address follows, without a new
  // page (standard 8.1 section 25.6).
  const here = () => `${window.location.pathname}${window.location.search}`;

  it("opens one location from the all-locations list", () => {
    const refresh = vi.fn(async () => null);
    render(<DashboardScreen initial={all} refresh={refresh} words={words} />);
    const list = screen.getByText("Clinic locations").closest("section") ?? document.body;
    fireEvent.click(within(list as HTMLElement).getAllByRole("button", { name: "Open" })[0]!);
    expect(here()).toBe(`/dashboard?b=${id(1)}`);
    expect(refresh).toHaveBeenCalledWith({
      from: all.day,
      to: all.day,
      branchId: id(1),
      workspaceId: null,
    });
  });

  it("the browser's back button brings back the figures of that address", async () => {
    window.history.replaceState(null, "", "/dashboard");
    const yesterday = { ...one, from: "2026-11-22", day: "2026-11-22" };
    const refresh = vi.fn(async (q: DashboardQuery) => (q.to === "2026-11-22" ? yesterday : one));
    render(<DashboardScreen initial={one} refresh={refresh} words={words} />);
    const pressed = (name: string) =>
      screen.getByRole("button", { name }).getAttribute("aria-pressed");
    await act(async () => void fireEvent.click(screen.getByRole("button", { name: "Yesterday" })));
    expect(pressed("Yesterday")).toBe("true");
    const back = async (address: string) => {
      window.history.replaceState(null, "", address);
      await act(async () => void window.dispatchEvent(new PopStateEvent("popstate")));
    };
    // The first address names no location: it stands for the one the page was opened with.
    await back("/dashboard");
    expect(refresh).toHaveBeenLastCalledWith({ ...none, branchId: id(1) });
    expect(pressed("Today")).toBe("true");
    await back("/dashboard?b=all&from=2026-11-01&to=2026-11-10");
    expect(refresh).toHaveBeenLastCalledWith({ ...none, from: "2026-11-01", to: "2026-11-10" });
    // Another page of HomeDesk is not this screen's business.
    const asked = refresh.mock.calls.length;
    await back("/orders");
    expect(refresh.mock.calls.length).toBe(asked);
  });

  it("goes to yesterday and to a chosen day", () => {
    const refresh = vi.fn(async () => null);
    render(<DashboardScreen initial={one} refresh={refresh} words={words} />);
    fireEvent.click(screen.getByRole("button", { name: "Yesterday" }));
    expect(here()).toBe(`/dashboard?b=${id(1)}&d=2026-11-22`);
    expect(refresh).toHaveBeenLastCalledWith({
      from: "2026-11-22",
      to: "2026-11-22",
      branchId: id(1),
      workspaceId: null,
    });
    fireEvent.change(screen.getByLabelText("Choose a day"), { target: { value: "2026-11-01" } });
    expect(here()).toBe(`/dashboard?b=${id(1)}&d=2026-11-01`);
    expect(refresh).toHaveBeenLastCalledWith({
      from: "2026-11-01",
      to: "2026-11-01",
      branchId: id(1),
      workspaceId: null,
    });
    expect(screen.getByRole("button", { name: "Today" }).getAttribute("aria-pressed")).toBe("true");
    expect((screen.getByRole("button", { name: "Day after" }) as HTMLButtonElement).disabled).toBe(
      true,
    );
  });

  it("shows a period against as many days before it, and moves by its own length", () => {
    const refresh = vi.fn(async () => null);
    const week = { ...one, from: "2026-11-10", day: "2026-11-16", previous_from: "2026-11-03" };
    render(<DashboardScreen initial={week} refresh={refresh} words={words} />);
    expect(screen.getAllByText("+50% vs the 7 days before").length).toBeGreaterThan(0);
    // The list of one day's services belongs to one day.
    expect(screen.queryByText("PD-920001")).toBeNull();
    fireEvent.click(screen.getByRole("button", { name: "Earlier days" }));
    expect(here()).toBe(`/dashboard?b=${id(1)}&from=2026-11-03&to=2026-11-09`);
    fireEvent.click(screen.getByRole("button", { name: "Later days" }));
    expect(here()).toBe(`/dashboard?b=${id(1)}&from=2026-11-17&to=2026-11-23`);
    fireEvent.click(screen.getByRole("button", { name: "Last month" }));
    expect(here()).toBe(`/dashboard?b=${id(1)}&from=2026-10-01&to=2026-10-31`);
    fireEvent.change(screen.getByLabelText("Workspace"), { target: { value: id(11) } });
    expect(here()).toBe(`/dashboard?b=${id(1)}&w=${id(11)}&from=2026-11-10&to=2026-11-16`);
  });

  it("shows the further figures, and leaves no place for what was not sent", () => {
    const group = {
      type_label: "Clinic",
      sales: { today: 450, week: 900, month: 1200 },
      stages: [{ workspace: "Lab", stage: "New", tag: "new", orders: 4 }],
      late: 3,
      cancelled: [
        { reason: "customer_cancelled", orders: 2 },
        { reason: "Rain", orders: 1 },
      ],
    };
    const { rerender } = render(
      <DashboardScreen
        initial={{ ...one, more: { groups: [group], pay_later: null } }}
        refresh={vi.fn()}
        words={words}
      />,
    );
    expect(screen.getByText("Lab · New")).toBeTruthy();
    // The company's own word, and a reason the company made itself.
    expect(screen.getByText("Client cancelled")).toBeTruthy();
    expect(screen.getByText("Rain")).toBeTruthy();
    for (const missing of ["Cash with staff", "Leads", "Average rating", "Owed on Pay Later"])
      expect(screen.queryByText(missing)).toBeNull();
    rerender(
      <DashboardScreen
        key="2"
        initial={{
          ...one,
          more: {
            groups: [
              {
                ...group,
                cash: { held: 700, overdue: 50, drivers: 25 },
                leads: { entered: 8, converted: 3, became: 2, rate: 25 },
                ratings: { count: 1, average: 4.5, low: 0 },
              },
            ],
            pay_later: { owed: 999, customers: 2, oldest: "2026-10-01T10:00:00Z" },
          },
        }}
        refresh={vi.fn()}
        words={words}
      />,
    );
    expect(screen.getByText("25.0% became an order")).toBeTruthy();
    expect(screen.getByText("1 rating, 0 with 1 or 2 stars")).toBeTruthy();
    expect(screen.getByText(/^2 people, the oldest since/)).toBeTruthy();
    expect(screen.getByText("Overdue cash")).toBeTruthy();
  });

  it("lists one location's services without customer details", () => {
    render(<DashboardScreen initial={one} refresh={vi.fn()} words={words} />);
    expect(screen.getByText("Services of the day")).toBeTruthy();
    expect(screen.getByText("PD-920001")).toBeTruthy();
    expect(screen.getByText("Time: 10 to 12")).toBeTruthy();
    expect(screen.getByText("Not completed")).toBeTruthy();
    // No comparison: the location list has no "All locations" choice and no by-location card.
    expect(screen.queryByRole("option", { name: "All locations" })).toBeNull();
    expect(screen.queryByText("Revenue by location")).toBeNull();
    expect(screen.getByText("Revenue by workspace")).toBeTruthy();
  });
});

const access: DashboardAccess = {
  roles: [
    {
      id: id(30),
      name: "Owner",
      base_key: "owner",
      is_built_in: true,
      is_driver: false,
      view_dashboard: true,
      compare_branches: true,
      all_branches: true,
      is_view_only: false,
      staff_count: 1,
    },
    {
      id: id(31),
      name: "Senior viewer",
      base_key: null,
      is_built_in: false,
      is_driver: false,
      view_dashboard: true,
      compare_branches: false,
      all_branches: true,
      is_view_only: true,
      staff_count: 0,
    },
    {
      id: id(32),
      name: "Delivery driver",
      base_key: null,
      is_built_in: false,
      is_driver: true,
      view_dashboard: false,
      compare_branches: false,
      all_branches: false,
      is_view_only: false,
      staff_count: 2,
    },
  ],
};

describe("dashboard access", () => {
  it("switches a key of a custom role and shows the database's refusal in words", async () => {
    const setRoleKey = vi
      .fn()
      .mockResolvedValueOnce({ ok: true, data: {} })
      .mockResolvedValueOnce({ ok: false, errors: ["not_allowed"] });
    const reload = vi.fn().mockResolvedValue(access);
    render(
      <DashboardAccessScreen
        initial={access}
        actions={{ setRoleKey, createViewerRole: vi.fn(), reload }}
      />,
    );
    const switches = screen.getAllByRole("switch", { name: "Compare all locations" });
    await act(async () => fireEvent.click(switches[0]!));
    expect(setRoleKey).toHaveBeenCalledWith(
      {
        roleId: id(31),
        key: "insights.compare_branches",
        on: true,
      },
      expect.any(String),
    );
    expect(screen.getByRole("status").textContent).toBe("Saved");
    await act(async () =>
      fireEvent.click(screen.getAllByRole("switch", { name: "View dashboard" })[0]!),
    );
    expect(screen.getByRole("alert").textContent).toBe(
      "Only the Owner can change dashboard access.",
    );
  });

  it("shows only 'View dashboard' for a role without the dashboard, and built-in roles as fixed", () => {
    render(
      <DashboardAccessScreen
        initial={access}
        actions={{ setRoleKey: vi.fn(), createViewerRole: vi.fn(), reload: vi.fn() }}
      />,
    );
    expect(screen.getAllByRole("switch", { name: "View dashboard" })).toHaveLength(2);
    expect(screen.getAllByRole("switch", { name: "Every location" })).toHaveLength(2); // one role + the form
    expect(screen.getByText("Built-in role: fixed")).toBeTruthy();
    expect(screen.getByText("View only")).toBeTruthy();
  });

  it("creates a view-only role", async () => {
    const createViewerRole = vi.fn().mockResolvedValue({ ok: true, data: {} });
    render(
      <DashboardAccessScreen
        initial={access}
        actions={{
          setRoleKey: vi.fn(),
          createViewerRole,
          reload: vi.fn().mockResolvedValue(access),
        }}
      />,
    );
    fireEvent.change(screen.getByLabelText("Role name"), { target: { value: "Area head" } });
    await act(async () => fireEvent.click(screen.getByRole("button", { name: "Create role" })));
    expect(createViewerRole).toHaveBeenCalledWith(
      {
        name: "Area head",
        compare: false,
        allBranches: true,
      },
      expect.any(String),
    );
    expect(screen.getByRole("status").textContent).toContain("Role created");
  });
});
