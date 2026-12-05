import { describe, expect, it, vi } from "vitest";
import { fireEvent, render, screen } from "@testing-library/react";
import {
  isSettingsPath,
  mayOpen,
  railGroups,
  settingsItems,
  settingsSections,
} from "@/core/nav/visible";
import type { NavGroup } from "@/core/nav/types";
import { moduleRegistries } from "@/modules/registry.generated";
import { SettingsHome } from "@/modules/settings/components/SettingsHome";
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

describe("Settings is one page, not a list in the left menu", () => {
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

  it("lists an unsorted new setting under More settings instead of losing it", () => {
    const g: NavGroup[] = [
      {
        id: "settings",
        labelKey: "x",
        items: [{ id: "n", labelKey: "n", href: "/n", icon: "grid" }],
      },
    ];
    expect(settingsSections(settingsItems(g, "all")).map((s) => s.id)).toEqual(["more"]);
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

describe("Settings page", () => {
  const sections = [
    {
      id: "orders",
      title: "Workspaces and orders",
      hint: "h",
      icon: "orders",
      items: [
        {
          id: "a",
          label: "Stages",
          description: "The steps an order goes through",
          href: "/settings/stages",
          icon: "orders",
          scope: "roles" as const,
        },
        {
          id: "b",
          label: "Order uploads",
          description: "Photos and files",
          href: "/settings/uploads",
          icon: "package",
          scope: "ownerOnly" as const,
        },
      ],
    },
  ];
  it("finds a setting by a few letters and says when nothing matches", () => {
    render(
      <SettingsHome sections={sections} preferences={<p>prefs</p>} youTitle="Your preferences" />,
    );
    expect(screen.getByText("prefs")).toBeTruthy();
    const box = screen.getByLabelText("Find a setting");
    fireEvent.change(box, { target: { value: "photo" } });
    expect(screen.queryByText("Stages")).toBeNull();
    expect(screen.getByText("Order uploads")).toBeTruthy();
    fireEvent.change(box, { target: { value: "zzzz" } });
    expect(screen.getByRole("status").textContent).toMatch(/No setting matches/);
  });
});

describe("Settings page in the prototype layout (DL-2240)", () => {
  const sections = [
    {
      id: "orders",
      title: "Orders",
      hint: "h",
      icon: "orders",
      items: [
        {
          id: "a",
          label: "Stages",
          description: "d",
          href: "/settings/stages",
          icon: "orders",
          scope: "roles" as const,
        },
        {
          id: "b",
          label: "Roles",
          description: "d",
          href: "/staff/roles",
          icon: "users",
          scope: "ownerOnly" as const,
        },
      ],
    },
  ];
  it("lists the sections on the left and shows who may change each row", () => {
    render(
      <SettingsHome sections={sections} preferences={<p>prefs</p>} youTitle="Your preferences" />,
    );
    const nav = screen.getByRole("navigation", { name: "Settings sections" });
    const names = Array.from(nav.querySelectorAll("button")).map((b) => b.textContent);
    expect(names).toEqual(["Your preferences", "Orders"]);
    expect(screen.getByRole("heading", { name: "Orders" })).toBeTruthy();
    expect(screen.getByRole("link", { name: /Stages.*Owner and roles/ }).getAttribute("href")).toBe(
      "/settings/stages",
    );
    expect(screen.getByRole("link", { name: /Roles.*Owner only/ })).toBeTruthy();
    // No checkbox anywhere on the page.
    expect(document.querySelector('input[type="checkbox"]')).toBeNull();
  });
});
