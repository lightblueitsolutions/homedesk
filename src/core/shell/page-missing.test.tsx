import { beforeEach, describe, expect, it, vi } from "vitest";

const rpc = vi.fn(async () => ({ data: null, error: null }));
let cookieNames: string[] = [];
vi.mock("server-only", () => ({}));
vi.mock("next/server", () => ({ connection: async () => undefined }));
vi.mock("next/navigation", () => ({ redirect: vi.fn() }));
vi.mock("next/headers", () => ({
  cookies: async () => ({ getAll: () => cookieNames.map((name) => ({ name, value: "x" })) }),
}));
vi.mock("@supabase/ssr", () => ({ createServerClient: () => ({ rpc }) }));

const { WayOn } = await import("./PageMissing");

describe("an address that is not there (DL-6241)", () => {
  beforeEach(() => {
    rpc.mockClear();
    vi.stubEnv("NEXT_PUBLIC_SUPABASE_URL", "http://localhost");
    vi.stubEnv("NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY", "key");
  });

  it("leads a stranger to sign-in without asking the database who they are", async () => {
    cookieNames = ["theme"];
    expect((await WayOn()).props).toMatchObject({ href: "/sign-in" });
    expect(rpc).not.toHaveBeenCalled();
  });

  it("asks for somebody with a sign-in cookie, also one kept in parts", async () => {
    for (const name of ["sb-abc-auth-token", "sb-abc-auth-token.0"]) {
      cookieNames = [name];
      await WayOn();
    }
    expect(rpc).toHaveBeenCalledTimes(2);
    expect(rpc).toHaveBeenCalledWith("my_access");
  });
});
