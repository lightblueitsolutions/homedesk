import { beforeEach, describe, expect, it, vi } from "vitest";

// Standard 6.1 §8.4 (DL-3230): a refused Settings link lands on the first screen the person may
// view, never on a "no access" page, and never back on itself.
vi.mock("server-only", () => ({}));
const h = vi.hoisted(() => ({
  redirect: (to: string): never => {
    throw new Error(`redirect:${to}`);
  },
  me: {} as Record<string, unknown>,
}));
vi.mock("next/navigation", () => ({ redirect: h.redirect }));
vi.mock("@/core/auth/access", () => ({
  requireStaff: async () => h.me,
  can: (a: { isOwner: boolean; permissions: Record<string, string> }, k: string) =>
    a.isOwner || k in a.permissions,
}));
vi.mock("@/core/auth/company-plan", () => ({ companyPlan: async () => ({ modulesOff: [] }) }));
vi.mock("@/core/auth/supabase", () => ({ userClient: async () => ({}) }));
vi.mock("@/modules/setup/server/data", () => ({ loadSetup: async () => ({ finished: true }) }));
vi.mock("../components/SettingsMenu", () => ({ SettingsFrame: () => null }));

const { requireSetting, firstSettingsHref } = await import("./frame");

describe("requireSetting (§8.4)", () => {
  let me: Record<string, unknown>;
  beforeEach(() => {
    me = {};
  });

  it("lets someone holding the permission in", async () => {
    me = { isOwner: false, permissions: { "access.manage_settings": "full" } };
    h.me = me;
    await expect(requireSetting("access.manage_settings", "/settings/jobs")).resolves.toBe(me);
  });

  it("sends someone without it to the first Settings screen they may view", async () => {
    me = { isOwner: false, permissions: { "access.manage_staff": "full" } };
    h.me = me;
    const first = await firstSettingsHref(me as never);
    expect(first).toBeTruthy();
    await expect(requireSetting("access.manage_settings", "/settings/jobs")).rejects.toThrow(
      `redirect:${first}`,
    );
  });

  it("goes home when there is no Settings screen they may view", async () => {
    me = { isOwner: false, permissions: {} };
    h.me = me;
    await expect(requireSetting("access.manage_settings", "/settings/jobs")).rejects.toThrow(
      "redirect:/",
    );
  });
});
