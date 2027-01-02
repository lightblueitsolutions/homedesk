import { describe, expect, it } from "vitest";
import {
  adminErrorKeys,
  adminErrorText,
  branchCodeFits,
  filterStaff,
  sortStaff,
  splitAction,
  suggestUsername,
  USERNAME_RE,
  type StaffRow,
} from "./admin-model";
import { changedFields } from "./activity-changes";
import { groupPermissions, permissionScopes } from "./permission-groups";

const row = (o: Partial<StaffRow>): StaffRow => ({
  id: "x",
  fullName: "Asha Nair",
  username: "asha.nair",
  mobile: "9811122233",
  roleId: "r1",
  roleName: "Field Staff",
  status: "active",
  hasSignIn: true,
  branchIds: ["b1"],
  liveSessions: 0,
  lastSignedInAt: null,
  ...o,
});

describe("admin model", () => {
  it("turns the database's hint into language keys", () => {
    expect(adminErrorKeys({ hint: "last_owner", code: "23514" })).toEqual(["last_owner"]);
    expect(adminErrorKeys({ hint: "unknown_thing", code: "42501" })).toEqual(["not_allowed"]);
    expect(adminErrorKeys({ hint: null, code: "22023" })).toEqual(["value_invalid"]);
    expect(adminErrorKeys(null)).toEqual(["failed"]);
  });

  it("tells the Owner how many branches the plan allows (DL-5416)", () => {
    const refusal = {
      hint: "branch_limit",
      code: "P0001",
      message: "Your plan allows 3 branches. Contact HomeDesk to add more.",
    };
    expect(adminErrorKeys(refusal)).toEqual(["branch_limit:3"]);
    expect(adminErrorText("branch_limit:3")).toMatch(/limit of active .+ \(3\)\. Contact HomeDesk/);
    expect(adminErrorKeys({ ...refusal, message: null })).toEqual(["branch_limit"]);
    expect(adminErrorText("branch_limit")).toMatch(/plan's limit/);
  });

  it("offers own-jobs scopes only where section 4.6 has them", () => {
    expect(permissionScopes("money.record_payment")).toEqual(["full", "own"]);
    expect(permissionScopes("jobs.move_stage")).toContain("verification_only");
    expect(permissionScopes("customers.anonymise")).toEqual(["full"]);
  });

  it("groups permissions by module in catalogue order", () => {
    expect(
      groupPermissions([
        { key: "money.close_day", module: "money", sort_order: 130 },
        { key: "jobs.dispatch", module: "jobs", sort_order: 50 },
        { key: "jobs.cancel", module: "jobs", sort_order: 60 },
      ]),
    ).toEqual([
      { module: "jobs", keys: ["jobs.dispatch", "jobs.cancel"] },
      { module: "money", keys: ["money.close_day"] },
    ]);
  });

  it("suggests a valid username from a name", () => {
    expect(suggestUsername("Asha  Nair")).toBe("asha.nair");
    // Standard 5.1 (DL-2860): at least 3 characters.
    expect(suggestUsername("Jo")).toBe("jo1");
    expect(USERNAME_RE.test(suggestUsername("Mohammed Ibrahim Abdul Rahman Kunju"))).toBe(true);
  });

  it("filters staff by search, branch, role and status", () => {
    const rows = [
      row({ id: "1" }),
      row({
        id: "2",
        fullName: "Binu",
        username: "binu",
        mobile: "9000000002",
        status: "locked",
        branchIds: ["b2"],
      }),
      row({ id: "3", fullName: "Chitra", username: "chitra", hasSignIn: false }),
    ];
    const f = { q: "", branchId: "", roleId: "", status: "" as const };
    expect(filterStaff(rows, { ...f, q: "asha" }).map((r) => r.id)).toEqual(["1"]);
    expect(filterStaff(rows, { ...f, q: "00002" }).map((r) => r.id)).toEqual(["2"]);
    expect(filterStaff(rows, { ...f, branchId: "b2" }).map((r) => r.id)).toEqual(["2"]);
    expect(filterStaff(rows, { ...f, status: "no_sign_in" }).map((r) => r.id)).toEqual(["3"]);
    expect(sortStaff(rows)[0]!.id).toBe("2");
  });

  it("describes a log row's changes", () => {
    expect(splitAction("access.staff.updated")).toEqual({
      module: "access",
      record: "staff",
      verb: "updated",
    });
    expect(changedFields({ username: "a" }, { username: "b", tenant_id: "t" })).toEqual([
      { field: "username", from: "a", to: "b" },
    ]);
    expect(changedFields(null, { full_name: "X" })).toEqual([
      { field: "full_name", from: null, to: "X" },
    ]);
  });

  it("names a permission in words, as the role page does", () => {
    const of = (key: string) => changedFields(null, { permission_key: key })[0]!.to;
    expect(of("access.view_activity_log")).toBe("View activity log");
    expect(of("settings.delivery_offers.manage")).not.toMatch(/delivery_offers|settings\./);
    expect(of("a_key_of_yesterday")).toBe("a_key_of_yesterday");
  });
});

describe("Owner role only by handover (DL-2884)", () => {
  it("knows the Owner role and roles copied from it", async () => {
    const { isOwnerLikeRole } = await import("./admin-model");
    const roles = [
      { id: "o", baseKey: "owner", copiedFromRoleId: null },
      { id: "o2", baseKey: null, copiedFromRoleId: "o" },
      { id: "o3", baseKey: null, copiedFromRoleId: "o2" },
      { id: "m", baseKey: "manager", copiedFromRoleId: null },
      { id: "m2", baseKey: null, copiedFromRoleId: "m" },
    ];
    expect(isOwnerLikeRole("o", roles)).toBe(true);
    expect(isOwnerLikeRole("o3", roles)).toBe(true);
    expect(isOwnerLikeRole("m2", roles)).toBe(false);
    expect(isOwnerLikeRole("missing", roles)).toBe(false);
  });
});

describe("branchCodeFits (standard 6.1 §3.6, DL-5259)", () => {
  it("takes 1 to 15 letters, digits, hyphens and dots starting with a letter or digit", () => {
    for (const c of ["1", "KOCHI-01", "A.B", "ABCDEFGHIJKLMNO", " mlp "])
      expect(branchCodeFits(c), c).toBe(true);
    for (const c of ["", "-1", ".A", "A B", "ABCDEFGHIJKLMNOP", "A/B"])
      expect(branchCodeFits(c), c).toBe(false);
  });
});
