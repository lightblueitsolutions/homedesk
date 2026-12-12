import { describe, expect, it } from "vitest";
import { maySetting } from "./settings-access";

const who = (keys: string[], isOwner = false) => ({
  isOwner,
  permissions: Object.fromEntries(keys.map((k) => [k, "full"])),
});

describe("maySetting (standard 6.1 §8.5)", () => {
  it("the Owner may use every screen", () => {
    expect(maySetting(who([], true), "stages", "delete")).toBe(true);
  });
  it("a screen's own key gives that screen only", () => {
    const w = who(["settings.stages.manage"]);
    expect(maySetting(w, "stages", "manage")).toBe(true);
    expect(maySetting(w, "stages", "view")).toBe(true);
    expect(maySetting(w, "stages", "delete")).toBe(false);
    expect(maySetting(w, "workspaces", "view")).toBe(false);
  });
  it("the key that already gave a screen still gives it (nobody loses access)", () => {
    expect(maySetting(who(["access.manage_settings"]), "stages", "delete")).toBe(true);
    expect(maySetting(who(["loyalty.manage_vouchers"]), "vouchers", "manage")).toBe(true);
    expect(maySetting(who(["access.manage_settings"]), "stages", "manage", false)).toBe(false);
  });
  it("an Owner-only screen stays the Owner's without its own key", () => {
    expect(maySetting(who(["access.manage_settings"]), "organisation", "view")).toBe(false);
  });
});
