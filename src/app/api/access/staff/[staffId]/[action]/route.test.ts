import { beforeEach, describe, expect, it, vi } from "vitest";
import en from "@/locales/en/access.json";

// A refused account action answers with a key the staff page has words for.
const keyedDoor = vi.fn();

vi.mock("server-only", () => ({}));
vi.mock("@/core/auth/access", async (original) => ({
  ...(await original<Record<string, unknown>>()),
  getAccess: async () => ({ kind: "staff", isOwner: true, permissions: {} }),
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
vi.mock("@/core/auth/supabase", () => ({ serverKeyClient: () => ({ rpc: vi.fn() }) }));
vi.mock("@/core/idempotency/server", async (original) => ({
  ...(await original<Record<string, unknown>>()),
  keyedDoor,
}));

const { POST } = await import("./route");

const reenable = () =>
  POST(
    new Request("https://homedesk.test/api/access/staff/x/reenable", {
      method: "POST",
      body: JSON.stringify({ reason: "Came back" }),
    }),
    {
      params: Promise.resolve({
        staffId: "d1c00000-0000-4000-8000-000000000003",
        action: "reenable",
      }),
    },
  );

beforeEach(() => keyedDoor.mockReset());

describe("staff account actions", () => {
  it.each(["needs_username", "mobile_not_usable", "last_owner"] as const)(
    "says why a person cannot be re-activated: %s",
    async (hint) => {
      keyedDoor.mockResolvedValue({ data: null, error: { code: "22023", hint } });
      const res = await reenable();
      expect(res.status).toBe(400);
      expect(await res.json()).toEqual({ error: hint });
      expect(en.actions.errors[hint]).toBeTruthy();
    },
  );
});
