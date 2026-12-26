import { describe, expect, it, vi } from "vitest";
import { act, fireEvent, render, screen, within } from "@testing-library/react";
import { DashboardScreen } from "./components/DashboardScreen";
import { DashboardAccessScreen } from "./components/DashboardAccessScreen";
import type { Dashboard, DashboardAccess } from "./model";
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
  day: "2026-11-23",
  previous_day: "2026-11-22",
  today: "2026-11-23",
  time_zone: "Asia/Kolkata",
  currency: "INR",
  can_compare: true,
  branch_id: null,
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
    render(<DashboardScreen initial={all} refresh={vi.fn()} />);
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
    render(<DashboardScreen initial={all} refresh={refresh} />);
    const list = screen.getByText("Clinic locations").closest("section") ?? document.body;
    fireEvent.click(within(list as HTMLElement).getAllByRole("button", { name: "Open" })[0]!);
    expect(here()).toBe(`/dashboard?b=${id(1)}`);
    expect(refresh).toHaveBeenCalledWith({ day: all.day, branchId: id(1) });
  });

  it("goes to yesterday and to a chosen day", () => {
    const refresh = vi.fn(async () => null);
    render(<DashboardScreen initial={one} refresh={refresh} />);
    fireEvent.click(screen.getByRole("button", { name: "Yesterday" }));
    expect(here()).toBe(`/dashboard?b=${id(1)}&d=2026-11-22`);
    expect(refresh).toHaveBeenLastCalledWith({ day: "2026-11-22", branchId: id(1) });
    fireEvent.change(screen.getByLabelText("Choose a day"), { target: { value: "2026-11-01" } });
    expect(here()).toBe(`/dashboard?b=${id(1)}&d=2026-11-01`);
    expect(refresh).toHaveBeenLastCalledWith({ day: "2026-11-01", branchId: id(1) });
    expect(screen.getByRole("button", { name: "Today" }).getAttribute("aria-pressed")).toBe("true");
    expect((screen.getByRole("button", { name: "Day after" }) as HTMLButtonElement).disabled).toBe(
      true,
    );
  });

  it("lists one location's services without customer details", () => {
    render(<DashboardScreen initial={one} refresh={vi.fn()} />);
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
      "Only the Super Admin can change dashboard access.",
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
