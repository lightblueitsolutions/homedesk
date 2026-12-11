import { describe, expect, it } from "vitest";
import { mayOpen } from "./visible";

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
