import { describe, expect, it } from "vitest";
import { setupAllows } from "./SetupGate";

describe("setup gate (standard 6.1 §2.5, DL-3343)", () => {
  it("lets the wizard, its step screens, Settings and the profile open", () => {
    for (const p of [
      "/setup",
      "/me",
      "/settings/company",
      "/settings/workspaces",
      "/branches/new",
      "/branches",
      "/staff/new",
      "/earnings/rules",
    ])
      expect(setupAllows(p), p).toBe(true);
  });
  it("sends every module screen back to the wizard", () => {
    for (const p of ["/", "/jobs", "/today", "/customers", "/money", "/setupx", "/staffing"])
      expect(setupAllows(p), p).toBe(false);
  });
});
