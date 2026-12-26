import { beforeEach, describe, expect, it, vi } from "vitest";

const world = vi.hoisted(() => ({
  mask: { data: null } as { data: { mask_phones: boolean } | null },
  logged: 0,
}));
vi.mock("server-only", () => ({}));
vi.mock("@/core/auth/config", () => ({
  supabaseUrl: () => "http://localhost",
  supabasePublishableKey: () => "public",
}));
vi.mock("@/core/auth/jwt", () => ({ sessionIdOf: () => "session" }));
vi.mock("@supabase/supabase-js", () => ({
  createClient: () => ({
    auth: { getUser: async () => ({ data: { user: { id: "u1" } }, error: null }) },
    rpc: async (name: string) => {
      if (name === "my_access") return { data: { kind: "staff" }, error: null };
      if (name === "ai_tool_log") world.logged += 1;
      return { data: null, error: null };
    },
    from: () => ({ select: () => ({ maybeSingle: async () => world.mask }) }),
  }),
}));
vi.mock("./tools", () => ({
  toolDescriptors: () => [],
  TOOLS: [
    {
      name: "find_customers",
      run: async () => ({
        ok: true,
        action: "Searched customers",
        changed: false,
        data: { customers: [{ name: "Asha", mobile: "+919847012345" }] },
      }),
    },
  ],
}));
import { serverFor } from "./mcp-server";

const claims = Buffer.from(JSON.stringify({ sub: "u1", client_id: "app" })).toString("base64url");
const answer = async () =>
  JSON.stringify(await (await serverFor(`h.${claims}.s`, "1")).callTool("find_customers", {}));

describe("the AI Assistant follows the company's phone hiding switch (DL-5247)", () => {
  beforeEach(() => (world.logged = 0));

  it("gives numbers in full while the switch is off", async () => {
    world.mask = { data: { mask_phones: false } };
    expect(await answer()).toContain("+919847012345");
    expect(world.logged).toBe(1);
  });

  it("gives only the last four digits while it is on, in every part of the answer", async () => {
    world.mask = { data: { mask_phones: true } };
    const out = await answer();
    expect(out).toContain("•••• 2345");
    expect(out).not.toContain("98470");
    expect(world.logged).toBe(1);
  });

  it("hides numbers when the switch cannot be read", async () => {
    world.mask = { data: null };
    expect(await answer()).not.toContain("98470");
  });
});
