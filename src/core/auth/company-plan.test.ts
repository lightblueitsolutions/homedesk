import { describe, expect, it, vi } from "vitest";
vi.mock("server-only", () => ({}));
vi.mock("./supabase", () => ({ userClient: vi.fn() }));
import { parseCompanyPlan } from "./company-plan";

describe("company plan", () => {
  it("lists the modules that are off", () => {
    const p = parseCompanyPlan({
      status: "read_only",
      paid_until: "2026-12-31",
      plan_name: "Core",
      allowed_branches: 2,
      modules: { jobs: true, leads: false, loyalty: false, appointments: true },
    });
    expect(p).toEqual({
      status: "read_only",
      paidUntil: "2026-12-31",
      planName: "Core",
      allowedBranches: 2,
      modulesOff: ["leads", "loyalty"],
    });
  });
  it("reads nothing for no company", () => {
    expect(parseCompanyPlan(null)).toBeNull();
  });
});
