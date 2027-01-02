import { beforeEach, expect, it, vi } from "vitest";
import { render, screen } from "@testing-library/react";
import FieldCashPage from "./page";

const answer = vi.hoisted(() => ({ cash: {} as Record<string, unknown> }));
vi.mock("next/navigation", () => ({ useRouter: () => ({ push: vi.fn(), refresh: vi.fn() }) }));
vi.mock("@/core/auth/access", () => ({ requireStaff: async () => ({ tenantId: "t" }) }));
vi.mock("@/core/auth/supabase", () => ({
  userClient: async () => ({ rpc: async () => answer.cash }),
}));
vi.mock("@/modules/money/server/data", () => ({
  loadMoneySettings: async () => ({ currency: "INR" }),
}));
vi.mock("@/app/(staff)/money/actions", () => ({ confirmHandover: vi.fn(), loadMyCash: vi.fn() }));

const cash = {
  cash_in_hand: 450,
  overdue: 0,
  oldest_collected_at: null,
  overdue_after_hours: 12,
  held: [],
  waiting: null,
  recent: [],
  server_time: "2026-12-27T06:00:00Z",
};

beforeEach(() => {
  answer.cash = { data: cash, error: null };
});

it("shows the cash the person holds", async () => {
  render(await FieldCashPage());
  expect(screen.getByText("₹450.00")).toBeTruthy();
});

it("never says that the person holds no cash when that could not be read", async () => {
  answer.cash = { data: null, error: { message: "timeout" } };
  const { container } = render(await FieldCashPage());
  expect(screen.getByRole("heading", { name: "Cash in hand" })).toBeTruthy();
  expect(screen.getByRole("alert").textContent).toMatch(/could not be opened/i);
  expect(container.textContent).not.toMatch(/₹|no cash/);
});
