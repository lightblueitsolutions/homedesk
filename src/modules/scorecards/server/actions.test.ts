import { beforeEach, describe, expect, it, vi } from "vitest";
import { keyed } from "@/core/idempotency/keyed";

type Answer = { data: unknown; error: { hint?: string; code?: string } | null };
let result: Answer;
let access: { kind: string; isOwner: boolean; permissions: Record<string, unknown> } | null;
let session: string | null;
const rpc = vi.fn(async () => result);

vi.mock("server-only", () => ({}));
vi.mock("next/headers", () => ({ headers: async () => new Headers() }));
vi.mock("@/core/auth/access", () => ({ getAccess: async () => access }));
vi.mock("@/core/auth/request", () => ({ visitorIp: () => "198.18.0.1" }));
vi.mock("@/core/auth/sign-in", () => ({ currentSessionId: async () => session }));
vi.mock("@/core/auth/supabase", () => ({
  serverKeyClient: () => ({ rpc }),
  userClient: async () => ({ rpc }),
}));

const { saveScorecards } = await import("./actions");
const { assignWinBack, saveWinBack } = await import("@/app/(staff)/leads/actions");
const item = "00000000-0000-4000-8000-000000000001";
const person = "00000000-0000-4000-8000-000000000002";

beforeEach(() => {
  rpc.mockClear();
  result = { data: { ok: true, data: {} }, error: null };
  session = "session";
  access = { kind: "staff", isOwner: true, permissions: {} };
});
const sent = () => (rpc.mock.calls[0] as unknown as [string, Record<string, unknown>])[1];

describe("saving the scorecards", () => {
  it("sends one call with the session, the verified address and a one-time key", async () => {
    expect(await keyed(saveScorecards, "test")({ deliveryWeight: 70, leaderboard: true })).toEqual({
      ok: true,
    });
    expect(rpc).toHaveBeenCalledOnce();
    expect(sent()).toMatchObject({
      p_door: "scorecard_action",
      p_action: "save_settings",
      p_session_id: "session",
      p_ip: "198.18.0.1",
      p_args: { delivery_weight: 70, leaderboard: true },
    });
  });

  it("refuses everyone but the Owner, and wrong weights, before the database", async () => {
    expect(await keyed(saveScorecards, "test")({ deliveryWeight: 101, leaderboard: true })).toEqual(
      {
        ok: false,
        errors: ["weight_invalid"],
      },
    );
    access = { kind: "staff", isOwner: false, permissions: { "access.manage_settings": "all" } };
    expect(await keyed(saveScorecards, "test")({ deliveryWeight: 50, leaderboard: true })).toEqual({
      ok: false,
      errors: ["not_allowed"],
    });
    access = null;
    expect(await keyed(saveScorecards, "test")({ deliveryWeight: 50, leaderboard: true })).toEqual({
      ok: false,
      errors: ["not_signed_in"],
    });
    expect(rpc).not.toHaveBeenCalled();
  });

  it("puts a refusal of the database in words", async () => {
    result = { data: null, error: { hint: "weight_invalid", code: "P0001" } };
    expect(await keyed(saveScorecards, "test")({ deliveryWeight: 50, leaderboard: false })).toEqual(
      {
        ok: false,
        errors: ["weight_invalid"],
      },
    );
  });
});

describe("the saves of the win-back list", () => {
  it("names the caller, or nobody", async () => {
    await keyed(assignWinBack, "test")({ itemId: item, staffId: person });
    expect(sent()).toMatchObject({
      p_door: "leads_action",
      p_action: "assign_item",
      p_args: { item_id: item, staff_id: person },
    });
    rpc.mockClear();
    await keyed(assignWinBack, "test")({ itemId: item, staffId: null });
    expect(sent()).toMatchObject({ p_args: { item_id: item, staff_id: null } });
    rpc.mockClear();
    expect(await keyed(assignWinBack, "test")({ itemId: item })).toEqual({
      ok: false,
      errors: ["value_invalid"],
    });
    expect(rpc).not.toHaveBeenCalled();
  });

  it("saves the Owner's rule, and nobody else's", async () => {
    await keyed(saveWinBack, "test")({ lapseDays: 90, perWorkspace: true });
    expect(sent()).toMatchObject({
      p_door: "leads_action",
      p_action: "save_win_back",
      p_args: { lapse_days: 90, per_workspace: true },
    });
    rpc.mockClear();
    expect(await keyed(saveWinBack, "test")({ lapseDays: 731, perWorkspace: true })).toEqual({
      ok: false,
      errors: ["lapse_days_invalid"],
    });
    access = { kind: "staff", isOwner: false, permissions: {} };
    expect(await keyed(saveWinBack, "test")({ lapseDays: 90, perWorkspace: true })).toEqual({
      ok: false,
      errors: ["not_allowed"],
    });
    expect(rpc).not.toHaveBeenCalled();
  });
});
