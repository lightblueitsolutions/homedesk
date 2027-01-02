import { describe, expect, it, vi } from "vitest";
import { readFileSync } from "node:fs";
import { fireEvent, render, screen } from "@testing-library/react";
import { AppShell } from "@/core/shell/AppShell";
import { staffMenu } from "@/core/shell/staff-menu";
import { FieldShell } from "@/core/shell/FieldShell";
import { LANDING_PAGES, landingChoices, landingHref } from "@/core/nav/landing";
import { moduleRegistries } from "@/modules/registry.generated";
import { NAV_ITEM_MODULES } from "@/core/nav/modules";
import { t } from "@/core/i18n";

const push = vi.fn();
const back = vi.fn();
vi.mock("next/navigation", () => ({
  useRouter: () => ({ push, back, refresh: vi.fn() }),
  usePathname: () => "/",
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

const sql = readFileSync("supabase/migrations/20261204100000_p3_landing_page.sql", "utf8");

describe("landing page list", () => {
  it("matches the database list, key, address, permission and portal", () => {
    for (const p of LANDING_PAGES) {
      const row = new RegExp(
        `\\('${p.key}',\\s+'${p.portal}',\\s+'${p.href}',\\s+${p.permission ? `'${p.permission}'` : "null"},\\s+${p.module ? `'${p.module}'` : "null"},`,
      );
      expect(sql, p.key).toMatch(row);
    }
    expect((sql.match(/^ {2}\('/gm) ?? []).length).toBe(LANDING_PAGES.length);
  });

  it("agrees with the left menu on address and permission for every staff screen", () => {
    const items = moduleRegistries.flatMap((r) => r.nav.flatMap((g) => g.items));
    const modules = NAV_ITEM_MODULES as Record<string, string>;
    for (const p of LANDING_PAGES.filter((x) => x.portal === "staff")) {
      expect(p.module, `${p.key} module`).toBe(modules[p.key]);
      const item = items.find((i) => i.id === p.key);
      expect(item, p.key).toBeDefined();
      expect(item!.href).toBe(p.href);
      expect(item!.permission).toBe(p.permission);
    }
  });

  it("has a name in the language file for every page", () => {
    for (const p of LANDING_PAGES) expect(t(p.labelKey)).not.toBe(p.labelKey);
  });

  it("uses a person's choice only when it is on their portal and their role may open it", () => {
    const may = (k: string) => k === "insights.view_dashboard";
    expect(landingHref("staff", "dashboard", may)).toBe("/dashboard");
    expect(landingHref("staff", "money-close", may)).toBe("/");
    expect(landingHref("staff", "field-cash", may)).toBe("/");
    expect(landingHref("field", "home", may)).toBe("/field");
    expect(landingHref("field", "field-cash", may)).toBe("/field/cash");
    expect(landingHref("staff", "nonsense", may)).toBe("/");
    expect(landingHref("staff", null, may)).toBe("/");
    expect(landingChoices("staff", may).map((p) => p.key)).toContain("dashboard");
    expect(landingChoices("staff", may).map((p) => p.key)).not.toContain("money-close");
    expect(landingChoices("field", () => false).every((p) => p.portal === "field")).toBe(true);
  });
});

describe("back button and logo", () => {
  it("shows Back next to Refresh and goes one step back", () => {
    back.mockClear();
    push.mockClear();
    Object.defineProperty(window.history, "length", { value: 3, configurable: true });
    render(
      <AppShell menu={staffMenu()} homeHref="/dashboard">
        <p>x</p>
      </AppShell>,
    );
    fireEvent.click(screen.getByRole("button", { name: "Back" }));
    expect(back).toHaveBeenCalled();
    expect(screen.getByRole("button", { name: "Refresh" })).toBeTruthy();
  });

  it("with no history, Back goes to the landing page", () => {
    push.mockClear();
    Object.defineProperty(window.history, "length", { value: 1, configurable: true });
    render(
      <AppShell menu={staffMenu()} homeHref="/dashboard">
        <p>x</p>
      </AppShell>,
    );
    fireEvent.click(screen.getByRole("button", { name: "Back" }));
    expect(push).toHaveBeenCalledWith("/dashboard");
  });

  it("the logo links to the person's landing page", () => {
    render(
      <AppShell menu={staffMenu()} homeHref="/dashboard">
        <p>x</p>
      </AppShell>,
    );
    const link = screen.getByRole("link", { name: "Go to my landing page" });
    expect(link.getAttribute("href")).toBe("/dashboard");
    push.mockClear();
    const brand = document.querySelector(".rail-menu__brand")!;
    fireEvent.click(brand);
    expect(push).toHaveBeenCalledWith("/dashboard");
  });

  it("the field screens have both too", () => {
    render(
      <FieldShell homeHref="/field/cash">
        <p>x</p>
      </FieldShell>,
    );
    expect(screen.getByRole("button", { name: "Back" })).toBeTruthy();
    expect(screen.getByRole("link", { name: "Go to my landing page" }).getAttribute("href")).toBe(
      "/field/cash",
    );
  });
});
