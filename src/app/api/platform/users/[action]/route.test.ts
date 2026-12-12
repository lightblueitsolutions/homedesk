import { beforeEach, describe, expect, it, vi } from "vitest";

// Platform users door: Super admin only on the server (Support is view only, staff never), and a
// sign-in made for a person the database refuses is removed again.
const rpc = vi.fn();
const createUser = vi.fn();
const deleteUser = vi.fn(async () => ({ error: null }));
let access: unknown = null;

vi.mock("server-only", () => ({}));
vi.mock("@/core/auth/access", () => ({
  getAccess: async () => access,
  isSuperAdmin: (a: { kind?: string; platformRole?: string } | null) =>
    a?.kind === "platform" && a.platformRole === "super_admin",
}));
vi.mock("@/core/auth/sign-in", () => ({ currentSessionId: async () => "session-1" }));
vi.mock("@/core/auth/request", () => ({
  siteOrigin: () => "https://homedesk.test",
  isSameOrigin: () => true,
  visitorIp: () => "198.18.0.1",
  deviceLabel: () => "Test",
  visitorPlace: () => null,
}));
vi.mock("@/core/auth/throttle", () => ({ signInAttempts: { allow: () => true } }));
vi.mock("@/core/auth/supabase", () => ({
  serverKeyClient: () => ({ rpc, auth: { admin: { createUser, deleteUser } } }),
}));

const { POST } = await import("./route");

const call = (action: string, body: Record<string, unknown>) =>
  POST(
    new Request(`https://homedesk.test/api/platform/users/${action}`, {
      method: "POST",
      body: JSON.stringify(body),
    }),
    { params: Promise.resolve({ action }) },
  );

const person = {
  full_name: "Asha K",
  username: "asha.k",
  email: "asha@example.com",
  role: "support",
};

beforeEach(() => {
  rpc.mockReset();
  createUser.mockReset();
  deleteUser.mockClear();
});

describe("platform users route", () => {
  it("refuses Support, staff (Owners too) and signed-out callers before touching anything", async () => {
    for (const a of [
      { kind: "platform", platformRole: "support" },
      { kind: "staff", isOwner: true },
      null,
    ]) {
      access = a;
      const res = await call("add", person);
      expect([401, 403]).toContain(res.status);
    }
    expect(createUser).not.toHaveBeenCalled();
    expect(rpc).not.toHaveBeenCalled();
  });

  it("adds a person with a random hidden address and returns their one-time link", async () => {
    access = { kind: "platform", platformRole: "super_admin" };
    createUser.mockResolvedValue({ data: { user: { id: "u-1" } }, error: null });
    rpc.mockResolvedValue({ data: { outcome: "ok", token: "tok_123" }, error: null });
    const res = await call("add", person);
    expect(res.status).toBe(200);
    expect(await res.json()).toEqual({ ok: true, link: "https://homedesk.test/link/tok_123" });
    const made = createUser.mock.calls[0]?.[0] as { email: string };
    expect(made.email).toMatch(/^p\.[0-9a-f]{32}@login\.homedesk\.invalid$/);
    expect(rpc).toHaveBeenCalledWith(
      "platform_user_action",
      expect.objectContaining({ p_session_id: "session-1", p_action: "add", p_target: "u-1" }),
    );
  });

  it("removes the new sign-in again when the database refuses the person", async () => {
    access = { kind: "platform", platformRole: "super_admin" };
    createUser.mockResolvedValue({ data: { user: { id: "u-2" } }, error: null });
    rpc.mockResolvedValue({ data: { outcome: "username_taken" }, error: null });
    const res = await call("add", person);
    expect(res.status).toBe(400);
    expect(await res.json()).toEqual({ error: "username_taken" });
    expect(deleteUser).toHaveBeenCalledWith("u-2");
  });

  it("checks the input before making any sign-in", async () => {
    access = { kind: "platform", platformRole: "super_admin" };
    const res = await call("add", { ...person, username: "x" });
    expect(res.status).toBe(400);
    expect(createUser).not.toHaveBeenCalled();
  });

  it("passes a role change through and never removes an existing person", async () => {
    access = { kind: "platform", platformRole: "super_admin" };
    rpc.mockResolvedValue({ data: { outcome: "last_super_admin" }, error: null });
    const res = await call("set_role", {
      user_id: "0f000000-0000-4000-8000-000000000001",
      role: "support",
    });
    expect(await res.json()).toEqual({ error: "last_super_admin" });
    expect(deleteUser).not.toHaveBeenCalled();
  });
});
