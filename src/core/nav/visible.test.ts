import { describe, expect, it } from "vitest";
import leads from "@/modules/leads/registry";
import { mayOpen, menuAccessOf } from "./visible";

describe("menu items with more than one permission", () => {
  const item = {
    id: "x",
    labelKey: "x",
    href: "/x",
    icon: "grid",
    permission: "access.manage_staff",
    alsoPermissions: ["access.branch_formats"],
  };
  it("shows for any one of them", () => {
    expect(mayOpen(item, ["access.branch_formats"])).toBe(true);
    expect(mayOpen(item, ["access.manage_staff"])).toBe(true);
    expect(mayOpen(item, ["jobs.view"])).toBe(false);
    expect(mayOpen(item, "all")).toBe(true);
  });
});

describe("menu items for those who hold a permission in full", () => {
  const item = {
    id: "x",
    labelKey: "x",
    href: "/x",
    icon: "grid",
    fullPermission: "money.record_payment",
    alsoPermissions: ["money.view_all_cash"],
  };
  it("stay hidden from a person who holds it for their own orders only", () => {
    expect(mayOpen(item, menuAccessOf(false, { "money.record_payment": "own" }))).toBe(false);
    expect(mayOpen(item, menuAccessOf(false, { "money.record_payment": "full" }))).toBe(true);
    expect(mayOpen(item, menuAccessOf(false, { "money.view_all_cash": "full" }))).toBe(true);
    expect(mayOpen(item, menuAccessOf(true, {}))).toBe(true);
  });
});

describe("the follow-up list in the menu", () => {
  const item = leads
    .nav!.flatMap((group) => group.items)
    .find((entry) => entry.href === "/follow-ups")!;
  it("shows for the desk and for people who work leads, not for field staff", () => {
    expect(mayOpen(item, ["jobs.view_queue"])).toBe(true);
    expect(mayOpen(item, ["leads.work_own"])).toBe(true);
    expect(mayOpen(item, ["field.my_jobs"])).toBe(false);
  });
});
