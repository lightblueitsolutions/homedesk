import { describe, expect, it, vi } from "vitest";
import { fireEvent, render, screen } from "@testing-library/react";
import {
  isSettingsPath,
  mayOpen,
  railGroups,
  settingsItems,
  settingsTree,
} from "@/core/nav/visible";
import {
  SETTINGS_GROUPS,
  SETTINGS_SCREENS,
  screenByNavId,
  screenKeys,
} from "@/core/nav/settings-screens";
import type { NavGroup } from "@/core/nav/types";
import { moduleRegistries } from "@/modules/registry.generated";
import { SettingsFrame } from "@/modules/settings/components/SettingsMenu";
import { AppShell } from "@/core/shell/AppShell";
import { t } from "@/core/i18n";

vi.mock("next/navigation", () => ({
  useRouter: () => ({ push: vi.fn(), refresh: vi.fn() }),
  usePathname: () => "/settings/stages",
  useSearchParams: () => new URLSearchParams(),
}));
window.matchMedia ??= ((query: string) => ({
  matches: true,
  media: query,
  onchange: null,
  addEventListener: () => {},
  removeEventListener: () => {},
  addListener: () => {},
  removeListener: () => {},
  dispatchEvent: () => false,
})) as typeof window.matchMedia;

const all = moduleRegistries.flatMap((r) => r.nav);

describe("Settings is not a list in the left menu", () => {
  it("keeps every settings item out of the left menu", () => {
    const rail = railGroups(all, "all");
    expect(rail.find((g) => g.id === "settings")).toBeUndefined();
    const hrefs = rail.flatMap((g) => g.items.map((i) => i.href));
    for (const h of ["/staff", "/branches", "/earnings/rules", "/customers/flags"]) {
      expect(hrefs).not.toContain(h);
    }
    expect(hrefs.some((h) => h.startsWith("/settings"))).toBe(false);
  });

  it("puts every settings screen on the Settings page, each with a plain description", () => {
    const items = settingsItems(all, "all");
    expect(items.length).toBeGreaterThan(15);
    for (const i of items) {
      expect(i.section, i.id).toBeTruthy();
      expect(i.descriptionKey, i.id).toBeTruthy();
      expect(t(i.descriptionKey!)).not.toBe(i.descriptionKey);
    }
    expect(items.map((i) => i.href)).toContain("/settings/payment-modes");
  });

  it("lists an unsorted new setting under Rule Settings > General instead of losing it", () => {
    const g: NavGroup[] = [
      {
        id: "settings",
        labelKey: "x",
        items: [{ id: "n", labelKey: "n", href: "/n", icon: "grid" }],
      },
    ];
    const tree = settingsTree(settingsItems(g, "all"));
    expect(tree.map((h) => h.id)).toEqual(["rule"]);
    expect(tree[0]!.groups[0]!.id).toBe("generalRules");
  });

  it("hides what a role cannot open, and owner-only screens from everyone but the owner", () => {
    const roles = { id: "r", labelKey: "r", href: "/staff/roles", icon: "users", ownerOnly: true };
    expect(mayOpen(roles, "all")).toBe(true);
    expect(mayOpen(roles, ["access.manage_staff"])).toBe(false);
    const ws = {
      id: "w",
      labelKey: "w",
      href: "/w",
      icon: "grid",
      permission: "access.manage_settings",
    };
    expect(mayOpen(ws, [])).toBe(false);
    expect(settingsItems(all, []).length).toBe(0);
    const rail = railGroups(all, ["jobs.view_queue"]).flatMap((g) => g.items.map((i) => i.id));
    expect(rail).toContain("jobs-home");
    expect(rail).not.toContain("money-overview");
  });

  it("starts the menu with the day's work and ends with Reports", () => {
    const ids = railGroups(all, "all").map((g) => g.id);
    expect(ids).toEqual(["work", "leads", "customers", "money", "earnings", "reports"]);
    expect(railGroups(all, "all")[0]!.items[0]!.id).toBe("home");
  });

  it("knows which screens belong to Settings", () => {
    const items = settingsItems(all, "all");
    expect(isSettingsPath("/settings", items)).toBe(true);
    expect(isSettingsPath("/staff/abc", items)).toBe(true);
    expect(isSettingsPath("/jobs", items)).toBe(false);
  });

  it("shows one Settings button in the menu, lit on a settings screen", () => {
    render(
      <AppShell>
        <p>body</p>
      </AppShell>,
    );
    const btn = screen.getByRole("button", { name: "Settings" });
    expect(btn.getAttribute("aria-current")).toBe("page");
    // Nothing else in the menu is a settings screen.
    expect(screen.queryByRole("button", { name: "Stages" })).toBeNull();
    expect(screen.queryByRole("button", { name: "Staff" })).toBeNull();
  });
});

describe("Settings structure (standard 6.1 §8, DL-3300..3303)", () => {
  const items = settingsItems(all, "all");
  const tree = settingsTree(items);

  it("has exactly three headings, in order", () => {
    expect(tree.map((h) => h.id)).toEqual(["master", "rule", "audit"]);
    expect(tree.map((h) => t(`settings.screens6.heads.${h.id}`))).toEqual([
      "Master Settings",
      "Rule Settings",
      "Audit Trail",
    ]);
  });

  it("places every settings screen of every module, none dropped (§8.9)", () => {
    for (const i of items) expect(screenByNavId(i.id), i.id).toBeTruthy();
    const inTree = tree.flatMap((h) => h.groups.flatMap((g) => g.items.map((i) => i.id)));
    expect(new Set(inTree)).toEqual(new Set(items.map((i) => i.id)));
    // The audit trail moved into Settings; it is no longer in the left menu.
    expect(inTree).toContain("company-activity");
    const rail = railGroups(all, "all").flatMap((g) => g.items.map((i) => i.id));
    expect(rail).not.toContain("company-activity");
  });

  it("keeps the §8.3 order at the top of Master Settings", () => {
    const master = tree[0]!.groups.flatMap((g) => g.items.map((i) => t(i.labelKey)));
    const want = [
      "Organisation Profile",
      "Location Master",
      "User Master",
      "Role Master",
      "Template Master",
    ];
    expect(master.filter((n) => want.includes(n))).toEqual(want);
  });

  it("uses Master only on the four list screens (§8.2), with names in Title Case", () => {
    for (const s of SETTINGS_SCREENS) {
      const name = t(`settings.screens6.names.${s.navId}`);
      expect(name, s.navId).not.toBe(`settings.screens6.names.${s.navId}`);
      expect(name[0], name).toBe(name[0]!.toUpperCase());
      if (name.includes("Master"))
        expect(["Location Master", "User Master", "Role Master", "Template Master"]).toContain(
          name,
        );
    }
    for (const g of SETTINGS_GROUPS)
      expect(t(`settings.screens6.groups.${g.id}`)).not.toBe(`settings.screens6.groups.${g.id}`);
  });

  it("gives every screen its own keys by screen type (§8.5)", () => {
    const prefixes = new Set<string>();
    for (const s of SETTINGS_SCREENS) {
      expect(prefixes.has(s.prefix), s.prefix).toBe(false);
      prefixes.add(s.prefix);
      const head = SETTINGS_GROUPS.find((g) => g.id === s.group)!.head;
      const keys = screenKeys(s);
      // AI Assistant is the Super Admin's, with no keys: the one AI control in Role Master is the
      // role's "AI assistant (MCP)" setting (Ibrahim, 13 Dec 2026; DL-3921).
      if (s.prefix === "ai_assistant") {
        expect(keys).toEqual([]);
        continue;
      }
      expect(keys).toContain(`settings.${s.prefix}.view`);
      if (head === "rule") expect(s.actions).toEqual(["view", "manage"]);
      if (head === "audit" || s.prefix === "subscription") expect(s.actions).toEqual(["view"]);
    }
  });

  it("shows a screen to someone holding only its new view key", () => {
    const ids = settingsItems(all, ["settings.stages.view"]).map((i) => i.id);
    expect(ids).toEqual(["settings-stages"]);
  });

  it("Create/Edit alone also shows the screen (it gives View, §8.6)", () => {
    const ids = settingsItems(all, ["settings.stages.manage"]).map((i) => i.id);
    expect(ids).toEqual(["settings-stages"]);
  });
});

describe("Settings menu frame", () => {
  const tree = settingsTree(settingsItems(all, "all"));
  it("shows the headings, opens and closes a group, finds a screen and marks the open one", () => {
    render(
      <SettingsFrame tree={tree}>
        <p>screen</p>
      </SettingsFrame>,
    );
    const nav = screen.getByRole("navigation", { name: "Settings menu" });
    expect(nav.textContent).toMatch(/Master Settings.*Rule Settings.*Audit Trail/);
    // usePathname is /settings/stages.
    const current = nav.querySelector('[aria-current="page"]');
    expect(current?.textContent).toBe("Stages");
    const people = screen.getByRole("button", { name: "Show or hide People & Access" });
    expect(people.getAttribute("aria-expanded")).toBe("true");
    fireEvent.click(people);
    expect(people.getAttribute("aria-expanded")).toBe("false");
    expect(nav.textContent).not.toMatch(/User Master/);
    fireEvent.change(screen.getByLabelText("Search settings"), { target: { value: "vehic" } });
    expect(nav.querySelectorAll("a").length).toBe(1);
    fireEvent.change(screen.getByLabelText("Search settings"), { target: { value: "zzzz" } });
    expect(screen.getByRole("status").textContent).toMatch(/No screen matches/);
    expect(screen.getByText("screen")).toBeTruthy();
  });
});
