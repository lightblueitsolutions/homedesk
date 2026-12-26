import { beforeEach, expect, it, vi } from "vitest";
import { render, screen } from "@testing-library/react";
import BalanceDuePage from "./page";

const answer = vi.hoisted(() => ({
  me: {} as Record<string, unknown>,
  due: {} as Record<string, unknown>,
}));
vi.mock("next/navigation", () => ({
  useRouter: () => ({ push: vi.fn(), refresh: vi.fn() }),
  notFound: () => {
    throw new Error("not found");
  },
}));
vi.mock("@/core/auth/access", () => ({ requireStaff: async () => answer.me }));
vi.mock("@/core/auth/supabase", () => ({
  userClient: async () => ({ rpc: async () => answer.due }),
}));
vi.mock("@/modules/money/server/data", () => ({
  loadMoneySettings: async () => ({ currency: "INR" }),
}));
vi.mock("../actions", () => ({ loadBalanceDue: vi.fn(), loadBillsToCheck: async () => [] }));
vi.mock("../bill-photos", () => ({ markBillPhotoSeen: vi.fn() }));

const person = (permissions: Record<string, string>) => ({
  kind: "staff",
  tenantId: "t",
  isOwner: false,
  permissions,
});
const open = async () => render(await BalanceDuePage());

beforeEach(() => {
  answer.me = person({ "money.record_payment": "full" });
  answer.due = { data: null, error: null };
});

it("says that no location is given to the person yet, instead of a missing page", async () => {
  await open();
  expect(screen.getByRole("heading", { name: "Balance due" })).toBeTruthy();
  expect(screen.getByText(/do not work in any/i)).toBeTruthy();
});
it("says that it could not be opened when the database does not answer", async () => {
  answer.due = { data: null, error: { message: "timeout" } };
  await open();
  expect(screen.getByRole("alert").textContent).toMatch(/could not be opened/i);
});
it("is no page at all for someone who works with their own orders only", async () => {
  answer.me = person({ "money.record_payment": "own" });
  await expect(open()).rejects.toThrow("not found");
});
