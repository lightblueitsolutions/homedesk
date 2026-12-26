import { beforeEach, describe, expect, it, vi } from "vitest";

const world = vi.hoisted(() => ({
  me: null as null | { kind: string; isOwner: boolean },
  error: null as unknown,
  sent: [] as unknown[][],
}));
vi.mock("@/core/auth/access", () => ({ getAccess: async () => world.me }));
vi.mock("@/core/auth/supabase", () => ({ userClient: async () => ({}) }));
vi.mock("@/core/idempotency/server", () => ({
  keyedRpc: async (...args: unknown[]) => {
    world.sent.push(args.slice(1));
    return { error: world.error };
  },
}));
import { setCompanyDisplay } from "./actions";

const both = { clockShowDate: false, maskPhones: true };

describe("saving the company's screen display (DL-3401, DL-3470)", () => {
  beforeEach(() => {
    world.me = { kind: "staff", isOwner: true };
    world.error = null;
    world.sent = [];
  });

  it("sends both switches with the one-time key", async () => {
    expect(await setCompanyDisplay(both, "key-1")).toBe(true);
    expect(world.sent).toEqual([
      ["set_company_display", { p_clock_show_date: false, p_mask_phones: true }, "key-1"],
    ]);
  });

  it("refuses everyone but the company's Super Admin before anything is sent", async () => {
    world.me = { kind: "staff", isOwner: false };
    expect(await setCompanyDisplay(both, "k")).toBe(false);
    world.me = null;
    expect(await setCompanyDisplay(both, "k")).toBe(false);
    expect(world.sent).toEqual([]);
  });

  it("refuses anything that is not two on/off values, and says when the save failed", async () => {
    for (const bad of [null, "x", { clockShowDate: true }, { clockShowDate: 1, maskPhones: true }])
      expect(await setCompanyDisplay(bad, "k")).toBe(false);
    expect(world.sent).toEqual([]);
    world.error = { message: "no" };
    expect(await setCompanyDisplay(both, "k")).toBe(false);
  });
});
