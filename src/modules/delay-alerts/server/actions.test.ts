import { keyed } from "@/core/idempotency/keyed";
import { beforeEach, describe, expect, it, vi } from "vitest";

let result: { data: unknown; error: { hint?: string; code?: string } | null } = {
  data: { ok: true, data: { id: "x" } },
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

const { saveDelaySettings } = await import("./actions");

const ID = "d1a00000-0000-4000-8000-000000000001";
const patch = {
  dispatchWithinMinutes: 60,
  completeWithinMinutes: 180,
  isAssignedAlerted: true,
  isBranchManagerAlerted: false,
  isReceptionistAlerted: true,
};

beforeEach(() => {
  rpc.mockClear();
  result = { data: { ok: true, data: { id: ID } }, error: null };
  session = "session";
  access = { kind: "staff", isOwner: false, permissions: { "access.manage_settings": "all" } };
});

describe("save delay settings", () => {
  it("sends one door call with the settings, the session and the verified address", async () => {
    expect(await keyed(saveDelaySettings, "test")(ID, patch)).toEqual({ ok: true });
    expect(rpc).toHaveBeenCalledOnce();
    const [fn, args] = rpc.mock.calls[0] as unknown as [string, Record<string, unknown>];
    expect(fn).toBe("keyed_action");
    expect(args.p_door).toBe("delay_alerts_action");
    expect(args).toEqual({
      p_door: "delay_alerts_action",
      p_request_key: expect.stringMatching(/^[0-9a-f-]{36}$/),
      p_session_id: "session",
      p_ip: "198.18.0.1",
      p_action: "save_settings",
      p_args: {
        id: ID,
        dispatch_within_minutes: 60,
        complete_within_minutes: 180,
        is_assigned_alerted: true,
        is_branch_manager_alerted: false,
        is_receptionist_alerted: true,
      },
    });
  });

  it("refuses without sign-in or the settings permission", async () => {
    access = null;
    expect(await keyed(saveDelaySettings, "test")(ID, patch)).toEqual({
      ok: false,
      errors: ["not_signed_in"],
    });
    access = { kind: "staff", isOwner: false, permissions: {} };
    expect(await keyed(saveDelaySettings, "test")(ID, patch)).toEqual({
      ok: false,
      errors: ["not_allowed"],
    });
    access = { kind: "staff", isOwner: true, permissions: {} };
    session = null;
    expect(await keyed(saveDelaySettings, "test")(ID, patch)).toEqual({
      ok: false,
      errors: ["not_signed_in"],
    });
    expect(rpc).not.toHaveBeenCalled();
  });

  it("refuses bad input before the database", async () => {
    expect((await keyed(saveDelaySettings, "test")("nope", patch)).ok).toBe(false);
    expect(
      await keyed(saveDelaySettings, "test")(ID, { ...patch, dispatchWithinMinutes: 2 }),
    ).toEqual({
      ok: false,
      errors: ["dispatch_invalid"],
    });
    expect(
      await keyed(saveDelaySettings, "test")(ID, {
        ...patch,
        isAssignedAlerted: "yes" as unknown as boolean,
      }),
    ).toEqual({ ok: false, errors: ["value_invalid"] });
    expect(rpc).not.toHaveBeenCalled();
  });

  it("turns database refusals into language keys", async () => {
    result = { data: null, error: { hint: "not_allowed", code: "42501" } };
    expect(await keyed(saveDelaySettings, "test")(ID, patch)).toEqual({
      ok: false,
      errors: ["not_allowed"],
    });
    result = { data: null, error: { hint: "complete_invalid", code: "23514" } };
    expect(await keyed(saveDelaySettings, "test")(ID, patch)).toEqual({
      ok: false,
      errors: ["complete_invalid"],
    });
    result = { data: null, error: { code: "XX000" } };
    expect(await keyed(saveDelaySettings, "test")(ID, patch)).toEqual({
      ok: false,
      errors: ["failed"],
    });
  });
});
