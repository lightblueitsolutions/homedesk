import { afterEach, describe, expect, it, vi } from "vitest";
import { NextRequest } from "next/server";

vi.mock("server-only", () => ({}));
vi.stubEnv("NEXT_PUBLIC_SUPABASE_URL", "http://database.invalid");
vi.stubEnv("NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY", "test");

let session: Record<string, unknown> = {};
const asked: string[] = [];
vi.mock("@supabase/ssr", () => ({
  createServerClient: () => ({
    auth: {
      getClaims: async () => ({ data: { claims: { sub: "u1", session_id: "s1" } } }),
      signOut: async () => ({}),
    },
    rpc: async (door: string) => {
      asked.push(door);
      return { data: session, error: null };
    },
  }),
}));

const { proxy } = await import("@/proxy");
const { clearMemory } = await import("@/core/auth/session-cache");

const live = {
  status: "live",
  kind: "staff",
  company_status: "active",
  modules_off: [],
  last_seen_at: new Date().toISOString(),
  idle_minutes: 60,
};
/** A press on a link inside the app: the only kind of page request that may use the memory. */
const press = (path: string) =>
  proxy(new NextRequest(`https://app.example${path}`, { headers: { rsc: "1" } }));

afterEach(() => {
  clearMemory();
  asked.length = 0;
});

// Standard 8.1 §5.7 (DL-5943): "Now" reaches a screen whose session was live a moment ago.
describe("an open session that begins to owe the second step", () => {
  it("opens the code page at once, although a live answer is still remembered", async () => {
    session = live;
    expect((await press("/jobs")).headers.get("location")).toBeNull();
    session = { ...live, status: "needs_code" };
    const res = await press("/sign-in/code");
    expect(res.headers.get("location")).toBeNull();
    expect(res.status).toBe(200);
  });
  it("sends every other press there from then on", async () => {
    session = live;
    await press("/jobs");
    session = { ...live, status: "needs_code" };
    await press("/sign-in/code");
    expect((await press("/jobs")).headers.get("location")).toMatch(/\/sign-in\/code$/);
  });
  it("still remembers a live answer for the other pages", async () => {
    session = live;
    await press("/jobs");
    await press("/jobs");
    expect(asked).toEqual(["my_session"]);
  });
});
