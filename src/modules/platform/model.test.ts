import { describe, expect, it } from "vitest";
import {
  filterTenants,
  newUserProblems,
  overBranchLimit,
  parseTenantFilter,
  priceOrNull,
  type TenantListRow,
} from "./model";

const row = (o: Partial<TenantListRow>): TenantListRow => ({
  tenantId: "t",
  displayName: "A",
  legalName: "A",
  organisationId: "1234567890",
  planKey: "core",
  planName: "Core",
  status: "active",
  billingCycle: "monthly",
  branchesUsed: 1,
  allowedBranches: 2,
  paidUntil: null,
  smsCredits: 0,
  mapLoadsThisMonth: 0,
  staffCount: 1,
  createdAt: "2026-11-23T00:00:00Z",
  ...o,
});

describe("tenant list filters (Phase 4 section 3.2)", () => {
  it("reads known states and plan keys, anything else means all", () => {
    expect(parseTenantFilter({ status: "read_only", plan: "growth" })).toEqual({
      status: "read_only",
      plan: "growth",
    });
    expect(parseTenantFilter({ status: "drop table", plan: "Robert'); --" })).toEqual({
      status: "all",
      plan: "all",
    });
    expect(parseTenantFilter({})).toEqual({ status: "all", plan: "all" });
  });

  it("filters by state and plan together", () => {
    const rows = [
      row({ tenantId: "1", status: "active", planKey: "core" }),
      row({ tenantId: "2", status: "suspended", planKey: "core" }),
      row({ tenantId: "3", status: "active", planKey: "full" }),
    ];
    expect(filterTenants(rows, { status: "active", plan: "all" }).map((r) => r.tenantId)).toEqual([
      "1",
      "3",
    ]);
    expect(filterTenants(rows, { status: "active", plan: "core" }).map((r) => r.tenantId)).toEqual([
      "1",
    ]);
    expect(filterTenants(rows, { status: "all", plan: "all" })).toHaveLength(3);
  });

  it("flags branches beyond the allowed number", () => {
    expect(overBranchLimit({ branchesUsed: 3, allowedBranches: 2 })).toBe(true);
    expect(overBranchLimit({ branchesUsed: 2, allowedBranches: 2 })).toBe(false);
    expect(overBranchLimit({ branchesUsed: 2, allowedBranches: null })).toBe(false);
  });
});

describe("new platform user (same rules as the database door)", () => {
  const ok = {
    fullName: "Asha K",
    username: "asha.k",
    email: "asha@example.com",
    role: "support" as const,
  };
  it("accepts a well-formed person", () => {
    expect(newUserProblems(ok)).toEqual([]);
  });
  it("names each problem", () => {
    expect(newUserProblems({ ...ok, fullName: " " })).toEqual(["name"]);
    expect(newUserProblems({ ...ok, username: "ab" })).toEqual(["username_format"]);
    expect(newUserProblems({ ...ok, username: "has space" })).toEqual(["username_format"]);
    expect(newUserProblems({ ...ok, email: "not-an-email" })).toEqual(["email"]);
    expect(newUserProblems({ ...ok, role: "owner" as never })).toEqual(["role"]);
  });
});

describe("prices Ibrahim has not set yet", () => {
  it("stay empty instead of becoming zero", () => {
    expect(priceOrNull(null)).toBeNull();
    expect(priceOrNull(undefined)).toBeNull();
    expect(priceOrNull("")).toBeNull();
    expect(priceOrNull("499.00")).toBe(499);
    expect(priceOrNull(0)).toBe(0);
  });
});

describe("priceInput", () => {
  it("reads empty as Not set, numbers as numbers and rejects the rest", async () => {
    const { priceInput } = await import("./model");
    expect(priceInput("")).toBeNull();
    expect(priceInput(" 999 ")).toBe(999);
    expect(priceInput("0.25")).toBe(0.25);
    expect(priceInput("-1")).toBeUndefined();
    expect(priceInput("1e3")).toBeUndefined();
  });
});

describe("subscription actions", () => {
  it("platform-wide actions are a subset of the door's actions", async () => {
    const { SUBSCRIPTION_ACTIONS, PLATFORM_WIDE_ACTIONS, REQUIRED_MODULE_KEYS, MODULE_KEYS } =
      await import("./model");
    for (const a of PLATFORM_WIDE_ACTIONS) expect(SUBSCRIPTION_ACTIONS).toContain(a);
    for (const k of REQUIRED_MODULE_KEYS) expect(MODULE_KEYS).toContain(k);
  });
});

describe("onboardProblems", () => {
  it("accepts a complete form and names the first problem otherwise", async () => {
    const { onboardProblems } = await import("./model");
    const ok = {
      legalName: "Sunrise Laundry Pvt Ltd",
      displayName: "",
      country: "IN" as const,
      currency: "INR",
      timeZone: "Asia/Kolkata",
      planKey: "core",
      billingCycle: "monthly" as const,
      allowedBranches: "2",
      paidUntil: "2027-01-31",
      ownerName: "Anitha",
      ownerMobile: "98470 12345",
      ownerEmail: "a@example.com",
      appointments: false,
      locationName: "",
      locationPhone: "",
      locationEmail: "",
    };
    expect(onboardProblems(ok)).toEqual([]);
    expect(onboardProblems({ ...ok, allowedBranches: "0" })[0]).toBe("branches");
    expect(onboardProblems({ ...ok, ownerMobile: "12" })[0]).toBe("owner_mobile");
    expect(onboardProblems({ ...ok, paidUntil: "" })[0]).toBe("paid_until");
  });

  it("checks the first location's name, phone and email only when typed (DL-3342)", async () => {
    const { onboardProblems } = await import("./model");
    const ok = {
      legalName: "Sunrise Laundry Pvt Ltd",
      displayName: "",
      country: "IN" as const,
      currency: "INR",
      timeZone: "Asia/Kolkata",
      planKey: "core",
      billingCycle: "monthly" as const,
      allowedBranches: "2",
      paidUntil: "2027-01-31",
      ownerName: "Anitha",
      ownerMobile: "98470 12345",
      ownerEmail: "a@example.com",
      appointments: false,
      locationName: "Kakkanad",
      locationPhone: "0484 2345678",
      locationEmail: "kakkanad@example.com",
    };
    expect(onboardProblems(ok)).toEqual([]);
    expect(onboardProblems({ ...ok, locationName: "K" })).toEqual(["location_name"]);
    expect(onboardProblems({ ...ok, locationPhone: "12" })).toEqual(["location_phone"]);
    expect(onboardProblems({ ...ok, locationEmail: "nope" })).toEqual(["location_email"]);
    expect(onboardProblems({ ...ok, legalName: "x".repeat(121) })).toEqual(["name"]);
  });
});
