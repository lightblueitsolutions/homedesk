import { beforeEach, describe, expect, it, vi } from "vitest";

const jar = vi.hoisted(() => ({ value: undefined as string | undefined, closed: [] as string[] }));
vi.mock("server-only", () => ({}));
vi.mock("next/headers", () => ({
  cookies: async () => ({
    get: () => (jar.value === undefined ? undefined : { value: jar.value }),
  }),
}));
vi.mock("@/core/auth/supabase", () => ({
  userClient: async () => {
    let id = "";
    const q = {
      select: () => q,
      eq: (column: string, value: unknown) => {
        if (column === "id") id = String(value);
        return q;
      },
      maybeSingle: async () => ({ data: jar.closed.includes(id) ? null : { id } }),
    };
    return { from: () => q };
  },
}));
import { activeBranch, pageBranch } from "./active";

const A = "00000000-0000-4000-8000-00000000000a";
const B = "00000000-0000-4000-8000-00000000000b";

describe("the location a page shows (DL-3460)", () => {
  beforeEach(() => {
    jar.value = undefined;
    jar.closed = [];
  });

  it("counts only a location the person works in", async () => {
    expect(await activeBranch([A])).toBeNull();
    jar.value = A;
    expect(await activeBranch([A])).toBe(A);
    expect(await activeBranch([B])).toBeNull(); // taken away, or a hand-made cookie
    jar.value = "' or 1=1";
    expect(await activeBranch([A])).toBeNull();
  });

  it("reads a location closed since it was picked as every location", async () => {
    jar.value = A;
    jar.closed = [A];
    expect(await activeBranch([A, B])).toBeNull();
    expect(await pageBranch(undefined, [A, B])).toBeUndefined();
  });

  it("lets the page's own address win, and all in the address means every location", async () => {
    jar.value = A;
    expect(await pageBranch(undefined, [A, B])).toBe(A);
    expect(await pageBranch(B, [A, B])).toBe(B);
    expect(await pageBranch("all", [A, B])).toBeUndefined();
  });
});
