import { describe, expect, it } from "vitest";
import { railGroups, settingsItems } from "@/core/nav/visible";
import { RAIL_ICON, RAIL_LAYOUT } from "@/core/nav/rail";
import type { NavGroup } from "@/core/nav/types";
import { activeMenuId } from "@/core/shell/AppShell";
import { t } from "@/core/i18n";
import { moduleRegistries } from "@/modules/registry.generated";

const all = moduleRegistries.flatMap((r) => r.nav);
const railIds = (access: "all" | string[]) =>
  railGroups(all, access).flatMap((g) => g.items.map((i) => i.id));

describe("the left menu", () => {
  it("shows every registered screen exactly once, in the menu or on the Settings page", () => {
    const registered = new Set(all.flatMap((g) => g.items.map((i) => i.id)));
    const shown = [...railIds("all"), ...settingsItems(all, "all").map((i) => i.id)];
    expect(new Set(shown).size).toBe(shown.length);
    expect(new Set(shown)).toEqual(registered);
  });

  it("names only screens that exist, and gives each its own icon", () => {
    const registered = new Set(all.flatMap((g) => g.items.map((i) => i.id)));
    for (const id of RAIL_LAYOUT.flatMap((g) => g.items)) expect(registered.has(id), id).toBe(true);
    for (const id of railIds("all")) expect(RAIL_ICON[id], id).toBeTruthy();
    const icons = Object.values(RAIL_ICON);
    expect(new Set(icons).size).toBe(icons.length);
  });

  it("labels every group in plain words", () => {
    for (const g of RAIL_LAYOUT) expect(t(g.labelKey, { plural: "Patients" })).not.toBe(g.labelKey);
  });

  it("keeps a new module's screen, before Reports", () => {
    const extra: NavGroup = {
      id: "stock",
      labelKey: "x",
      items: [{ id: "stock-list", labelKey: "x", href: "/stock", icon: "package" }],
    };
    const ids = railGroups([...all, extra], "all").map((g) => g.id);
    expect(ids.slice(-2)).toEqual(["stock", "reports"]);
  });

  it("gives a field person a short menu", () => {
    // Everyone has a scorecard of their own (DL-6330).
    expect(railIds([])).toEqual(["home", "field", "announcements", "scorecards"]);
  });
});

describe("which menu row is lit", () => {
  const hrefs = new Map([
    ["jobs-home", "/jobs"],
    ["jobs-new", "/jobs/new"],
    ["earnings-lines", "/earnings/lines"],
    ["earnings-settle", "/earnings/lines?settle"],
    ["home", "/"],
  ]);
  it("picks the closest address", () => {
    expect(activeMenuId("/jobs/new", null, hrefs)).toBe("jobs-new");
    expect(activeMenuId("/jobs/abc", null, hrefs)).toBe("jobs-home");
    expect(activeMenuId("/", null, hrefs)).toBe("home");
    expect(activeMenuId("/me", null, hrefs)).toBeUndefined();
  });
  it("tells Settle incentives from Incentive lines by the query", () => {
    expect(activeMenuId("/earnings/lines", new URLSearchParams(), hrefs)).toBe("earnings-lines");
    expect(activeMenuId("/earnings/lines", new URLSearchParams("settle"), hrefs)).toBe(
      "earnings-settle",
    );
  });
});
