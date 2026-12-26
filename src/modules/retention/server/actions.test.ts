import { keyed } from "@/core/idempotency/keyed";
import { beforeEach, describe, expect, it, vi } from "vitest";

let result: { data: unknown; error: { hint?: string; code?: string } | null } = {
  data: { ok: true, data: { photos: 4, location_rows: 9 } },
  error: null,
};
let access: { kind: string; isOwner: boolean; permissions: Record<string, unknown> } | null;
let session: string | null = "session";
const rpc = vi.fn(async () => result);

vi.mock("server-only", () => ({}));
vi.mock("next/headers", () => ({ headers: async () => new Headers() }));
vi.mock("@/core/auth/access", () => ({ getAccess: async () => access }));
vi.mock("@/core/auth/request", () => ({ visitorIp: () => "198.18.0.1" }));
vi.mock("@/core/auth/sign-in", () => ({ currentSessionId: async () => session }));
vi.mock("@/core/auth/supabase", () => ({ serverKeyClient: () => ({ rpc }) }));

const { previewRetention, saveRetention } = await import("./actions");

const patch = { photoMonths: 6, locationHistoryDays: 14 };

beforeEach(() => {
  rpc.mockClear();
  result = { data: { ok: true, data: { photos: 4, location_rows: 9 } }, error: null };
  session = "session";
  access = { kind: "staff", isOwner: true, permissions: {} };
});

describe("retention actions", () => {
  it("saves with one door call carrying the session, the verified address and the limits", async () => {
    expect(await keyed(saveRetention, "test")(patch)).toEqual({
      ok: true,
      counts: { photos: 4, locationRows: 9 },
    });
    expect(rpc).toHaveBeenCalledOnce();
    const [fn, args] = rpc.mock.calls[0] as unknown as [string, Record<string, unknown>];
    expect(fn).toBe("keyed_action");
    expect(args.p_door).toBe("retention_action");
    expect(args).toEqual({
      p_door: "retention_action",
      p_request_key: expect.stringMatching(/^[0-9a-f-]{36}$/),
      p_session_id: "session",
      p_ip: "198.18.0.1",
      p_action: "save_settings",
      p_args: { photo_months: 6, location_history_days: 14 },
    });
  });

  it("previews with the preview action", async () => {
    expect(await previewRetention(patch)).toEqual({
      ok: true,
      counts: { photos: 4, locationRows: 9 },
    });
    const [, args] = rpc.mock.calls[0] as unknown as [string, Record<string, unknown>];
    expect(args.p_action).toBe("preview");
  });

  it("refuses anyone but the Owner before calling the database", async () => {
    access = { kind: "staff", isOwner: false, permissions: { "access.manage_settings": "all" } };
    expect(await keyed(saveRetention, "test")(patch)).toEqual({
      ok: false,
      errors: ["not_allowed"],
    });
    access = null;
    expect(await keyed(saveRetention, "test")(patch)).toEqual({
      ok: false,
      errors: ["not_signed_in"],
    });
    expect(rpc).not.toHaveBeenCalled();
  });

  it("checks the ranges before calling the database", async () => {
    expect(await keyed(saveRetention, "test")({ photoMonths: 2, locationHistoryDays: 31 })).toEqual(
      {
        ok: false,
        errors: ["photo_months_invalid", "location_days_invalid"],
      },
    );
    expect(rpc).not.toHaveBeenCalled();
  });

  it("needs a live session", async () => {
    session = null;
    expect(await keyed(saveRetention, "test")(patch)).toEqual({
      ok: false,
      errors: ["not_signed_in"],
    });
  });

  it("turns a database refusal into its rule key", async () => {
    result = { data: null, error: { hint: "location_days_invalid", code: "23514" } };
    expect(await keyed(saveRetention, "test")(patch)).toEqual({
      ok: false,
      errors: ["location_days_invalid"],
    });
    result = { data: null, error: { code: "42501" } };
    expect(await keyed(saveRetention, "test")(patch)).toEqual({
      ok: false,
      errors: ["not_allowed"],
    });
    result = { data: null, error: { code: "XX000" } };
    expect(await keyed(saveRetention, "test")(patch)).toEqual({ ok: false, errors: ["failed"] });
  });
});
