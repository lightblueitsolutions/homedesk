import { beforeEach, describe, expect, it, vi } from "vitest";
import { render, screen } from "@testing-library/react";

// Home when a page of a switched-off part was asked for (Phase 4 section 6.4): it says why the
// person is here, and never sends them back to a page that is off.
let me: Record<string, unknown>;
let off: string[];
let tiles: boolean;
let answer: Record<string, unknown> | null;

vi.mock("server-only", () => ({}));
vi.mock("next/navigation", () => ({
  redirect: (to: string) => {
    throw new Error(`redirect ${to}`);
  },
}));
vi.mock("@/core/auth/access", () => ({ requireStaff: async () => me, can: () => true }));
vi.mock("@/core/auth/supabase", () => ({ userClient: async () => ({}) }));
vi.mock("@/core/branch/active", () => ({ pageBranch: async (b?: string) => b ?? null }));
vi.mock("@/core/auth/company-plan", () => ({
  moduleOn: async (m: string) => !off.includes(m),
}));
vi.mock("@/modules/today/model", () => ({ hasAnyTile: () => tiles, isUuid: () => false }));
vi.mock("@/modules/today/server/data", () => ({ loadToday: async () => ({ branches: [] }) }));
vi.mock("@/modules/today/server/home", () => ({
  loadHomePanels: async () => ({}),
  startHome: () => ({ branchId: null, answer: Promise.resolve(answer) }),
}));
vi.mock("@/modules/today/components/TodayBoard", () => ({ TodayBoard: () => <p>{"board"}</p> }));
vi.mock("../today/actions", () => ({ refreshHome: vi.fn(), refreshToday: vi.fn() }));
vi.mock("../jobs/actions", () => ({
  cancelWithCategory: vi.fn(),
  confirmLead: vi.fn(),
  setLeadLocation: vi.fn(),
}));

const { default: HomePage } = await import("./page");
const open = async (query: { b?: string; module?: string }) =>
  render(await HomePage({ searchParams: Promise.resolve(query) }));

beforeEach(() => {
  me = { tenantId: "t", isOwner: false, branchIds: [] };
  off = [];
  tiles = true;
  answer = null;
});

describe("home", () => {
  it("says nothing about the plan on a normal visit", async () => {
    await open({});
    expect(screen.getByText("board")).toBeTruthy();
    expect(screen.queryByRole("status")).toBeNull();
  });

  it("tells a person that the page they opened is not in the plan, and whom to ask", async () => {
    await open({ module: "off" });
    expect(screen.getByRole("status").textContent).toContain(
      "This part of HomeDesk is not in your company's plan. Ask your Super Admin",
    );
    expect(screen.queryByRole("link")).toBeNull();
    expect(screen.getByText("board")).toBeTruthy();
  });

  it("leads the Super Admin to the plan", async () => {
    me = { tenantId: "t", isOwner: true };
    await open({ module: "off" });
    expect(screen.getByRole("link", { name: "See your plan" }).getAttribute("href")).toBe(
      "/settings/subscription",
    );
  });

  it("sends a view-only person to the dashboard only when the plan has it", async () => {
    tiles = false;
    await expect(open({})).rejects.toThrow("redirect /dashboard");
    off = ["insights"];
    await open({ module: "off" });
    expect(screen.getByText("board")).toBeTruthy();
  });

  it("sends the Super Admin of a new company to the set-up, and nobody else", async () => {
    answer = { setup: { done_steps: ["company"], skipped_steps: [], finished_at: null } };
    await open({});
    me = { tenantId: "t", isOwner: true, branchIds: [] };
    await expect(open({})).rejects.toThrow("redirect /setup");
    // A read that failed never sends anyone away.
    answer = null;
    await open({});
  });
});
