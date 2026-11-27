import { describe, expect, it } from "vitest";
import { routeModule, withoutOffModules } from "./modules";

describe("module switch layer on the screens", () => {
  it("knows which module a page belongs to", () => {
    expect(routeModule("/leads")).toBe("leads");
    expect(routeModule("/leads/all")).toBe("leads");
    expect(routeModule("/leadsx")).toBeNull();
    expect(routeModule("/dashboard")).toBe("insights");
    expect(routeModule("/settings/dashboard")).toBe("insights");
    expect(routeModule("/today/sheet")).toBeNull();
    expect(routeModule("/follow-ups")).toBeNull();
  });

  it("drops the menu rows of modules that are off, and only those", () => {
    const groups = [
      {
        id: "workspace",
        labelKey: "x",
        items: [
          { id: "leads-mine", labelKey: "a", href: "/leads", icon: "users" },
          { id: "leads-follow-ups", labelKey: "b", href: "/follow-ups", icon: "clock" },
          { id: "dashboard", labelKey: "c", href: "/dashboard", icon: "chart" },
        ],
      },
    ];
    expect(withoutOffModules(groups, ["leads"])[0]!.items.map((i) => i.id)).toEqual([
      "leads-follow-ups",
      "dashboard",
    ]);
    expect(withoutOffModules(groups, [])).toBe(groups);
  });
});
