import { beforeEach, describe, expect, it, vi } from "vitest";

const world = vi.hoisted(() => ({
  me: null as null | { kind: string; branchIds: string[] },
  set: vi.fn(),
  delete: vi.fn(),
}));
vi.mock("server-only", () => ({}));
vi.mock("next/headers", () => ({
  cookies: async () => ({ set: world.set, delete: world.delete, get: () => undefined }),
}));
vi.mock("@/core/auth/access", () => ({ getAccess: async () => world.me }));
vi.mock("@/core/auth/supabase", () => ({ userClient: async () => ({}) }));
import { setActiveBranch } from "./actions";

const A = "00000000-0000-4000-8000-00000000000a";

describe("remembering the picked location (DL-3460)", () => {
  beforeEach(() => {
    world.me = { kind: "staff", branchIds: [A] };
    world.set.mockReset();
    world.delete.mockReset();
  });

  it("keeps one of the person's own locations, out of reach of scripts on the page", async () => {
    expect(await setActiveBranch(A)).toBe(true);
    expect(world.set).toHaveBeenCalledWith(
      "hd_branch",
      A,
      expect.objectContaining({ httpOnly: true, sameSite: "lax", path: "/" }),
    );
  });

  it("forgets it for All", async () => {
    expect(await setActiveBranch(null)).toBe(true);
    expect(world.delete).toHaveBeenCalledWith("hd_branch");
    expect(world.set).not.toHaveBeenCalled();
  });

  it("refuses another location, anything odd, and anyone not signed in as staff", async () => {
    expect(await setActiveBranch("00000000-0000-4000-8000-00000000000b")).toBe(false);
    expect(await setActiveBranch({ id: A })).toBe(false);
    world.me = null;
    expect(await setActiveBranch(A)).toBe(false);
    expect(world.set).not.toHaveBeenCalled();
  });
});
