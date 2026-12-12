import { describe, expect, it } from "vitest";
import { parseSuspendedPage } from "./model";

const base = {
  company: "Demo Healthcare",
  time_zone: "Asia/Kolkata",
  date_format: "DD/MM/YYYY",
  suspended_at: "2026-12-01T20:00:00Z",
  kept_until: "2027-03-01T20:00:00Z",
  is_super_admin: true,
  plan_name: "Full",
  billing_cycle: "monthly",
  paid_until: "2026-10-31",
};

describe("parseSuspendedPage", () => {
  it("is null when the database has no page for the person", () => {
    expect(parseSuspendedPage(null)).toBeNull();
    expect(parseSuspendedPage({})).toBeNull();
  });

  it("formats the dates in the company's time zone and date format", () => {
    const p = parseSuspendedPage(base)!;
    expect(p.suspendedOn).toBe("02/12/2026");
    expect(p.keptUntil).toBe("02/03/2027");
    expect(p.paidUntil).toBe("31/10/2026");
    expect(p.planName).toBe("Full");
    expect(p.billingCycle).toBe("monthly");
  });

  it("never moves the paid-until day, whatever the time zone", () => {
    const p = parseSuspendedPage({ ...base, time_zone: "America/Los_Angeles" })!;
    expect(p.paidUntil).toBe("31/10/2026");
  });

  it("shows the subscription only to the Super Admin", () => {
    const p = parseSuspendedPage({ ...base, is_super_admin: false })!;
    expect(p.isSuperAdmin).toBe(false);
    expect(p.planName).toBeNull();
    expect(p.billingCycle).toBeNull();
    expect(p.paidUntil).toBeNull();
  });
});
