import { describe, expect, it } from "vitest";
import { moduleRegistries } from "@/modules/registry.generated";
import { NAV_ITEM_MODULES, routeModule, withoutOffModules } from "./modules";

describe("module switch layer on the screens", () => {
  it("knows which module a page belongs to", () => {
    expect(routeModule("/leads")).toBe("leads");
    expect(routeModule("/leads/all")).toBe("leads");
    expect(routeModule("/leadsx")).toBeNull();
    expect(routeModule("/dashboard")).toBe("insights");
    expect(routeModule("/settings/dashboard")).toBe("insights");
    expect(routeModule("/today/sheet")).toBeNull();
    expect(routeModule("/follow-ups")).toBeNull();
    expect(routeModule("/settings/loyalty")).toBe("loyalty");
    expect(routeModule("/settings/vouchers")).toBe("loyalty");
    expect(routeModule("/settings/delivery-offers")).toBe("loyalty");
    expect(routeModule("/settings/memberships")).toBe("loyalty");
    expect(routeModule("/settings/referrals")).toBe("loyalty");
    expect(routeModule("/earnings/promoter-pay")).toBe("loyalty");
    expect(routeModule("/earnings/lines")).toBeNull();
    expect(routeModule("/appointments")).toBe("appointments");
    expect(routeModule("/reports/points")).toBe("loyalty");
    expect(routeModule("/reports")).toBeNull();
  });

  it("hides a menu row exactly when its page belongs to a switchable module", () => {
    // A page added to a switchable module must also lose its menu row, and the other way round.
    for (const item of moduleRegistries.flatMap((r) => r.nav).flatMap((g) => g.items)) {
      const page = routeModule(item.href.split("?")[0]!);
      expect({ id: item.id, module: NAV_ITEM_MODULES[item.id] ?? null }).toEqual({
        id: item.id,
        module: page,
      });
    }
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
