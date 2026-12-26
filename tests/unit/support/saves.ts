import { beforeEach, describe, expect, it, vi } from "vitest";

// Money saves (server actions) with their outside world replaced: who is signed in, the session
// and the two ways into the database. Each file lists its saves in a table: what a good save
// sends, and what is refused before it reaches the database.

export const id = (n: number) => `${String(n).repeat(8)}-1111-4111-8111-111111111111`;
export const KEY = "99999999-9999-4999-8999-999999999999";
export const SESSION = "22222222-2222-4222-8222-222222222222";
const IP = "198.51.100.9";

type Me = { kind: string; isOwner?: boolean; tenantId?: string } | null;
type Answer = { data: unknown; error: { hint?: string | null; code?: string } | null };

export const world = {
  me: null as Me,
  session: null as string | null,
  permissions: new Set<string>(),
  /** The server-only door: every change. */
  door: vi.fn<(fn: string, args: Record<string, unknown>) => Promise<Answer>>(),
  /** The person's own client: every read. */
  own: vi.fn<(fn: string, args: Record<string, unknown>) => Promise<Answer>>(),
};

/** Call before importing the actions. */
export function replaceWorld(extra: Record<string, unknown> = {}) {
  vi.doMock("server-only", () => ({}));
  vi.doMock("next/headers", () => ({ headers: async () => new Headers() }));
  vi.doMock("@/core/auth/access", () => ({
    getAccess: async () => world.me,
    can: (_me: unknown, permission: string) => world.permissions.has(permission),
  }));
  vi.doMock("@/core/auth/request", () => ({ visitorIp: () => IP }));
  vi.doMock("@/core/auth/sign-in", () => ({ currentSessionId: async () => world.session }));
  vi.doMock("@/core/auth/supabase", () => ({
    userClient: async () => ({ rpc: world.own, ...extra }),
    serverKeyClient: () => ({ rpc: world.door }),
  }));
  beforeEach(() => {
    world.me = { kind: "staff", isOwner: true, tenantId: "t1" };
    world.session = SESSION;
    world.permissions = new Set();
    world.door.mockReset().mockResolvedValue({ data: { data: { saved: 1 } }, error: null });
    world.own.mockReset().mockResolvedValue({ data: { shown: 1 }, error: null });
  });
}

export interface Save {
  run: (input: never, requestKey: string) => Promise<unknown>;
  /** The database door and the action asked of it. */
  door: string;
  action: string;
  good: unknown;
  /** What reaches the database, exactly. */
  sends: Record<string, unknown>;
  /** One change to the good input each, with the answer the person gets. */
  refuses: Array<[change: unknown, error: string]>;
}

/** The change laid over the good input; anything but a plain object takes its place. */
const changed = (good: unknown, change: unknown) =>
  change && typeof change === "object" && !Array.isArray(change)
    ? { ...(good as object), ...change }
    : change;

export function describeSaves(
  title: string,
  saves: Record<string, Save>,
  // A door asked directly carries the key in its arguments; a keyed door carries it beside them.
  isKeyed: boolean,
  refusal: (error: string) => unknown = (error) => ({ ok: false, errors: [error] }),
) {
  describe(title, () => {
    describe.each(Object.entries(saves))("%s", (_name, s) => {
      const run = (input: unknown) => s.run(input as never, KEY);
      it("sends exactly what was typed, as the person's own session", async () => {
        expect(await run(s.good)).toMatchObject({ ok: true });
        expect(world.door).toHaveBeenCalledExactlyOnceWith(isKeyed ? "keyed_action" : s.door, {
          ...(isKeyed ? { p_door: s.door, p_request_key: KEY } : {}),
          p_session_id: SESSION,
          p_ip: IP,
          p_action: s.action,
          p_args: s.sends,
        });
      });
      it("refuses a wrong shape before the database", async () => {
        for (const [change, error] of s.refuses) {
          expect(await run(changed(s.good, change)), JSON.stringify(change)).toEqual(
            refusal(error),
          );
        }
        expect(world.door).not.toHaveBeenCalled();
      });
      it("refuses a person who is not signed in as staff", async () => {
        world.session = null;
        expect(await run(s.good)).toEqual(refusal("not_signed_in"));
        world.me = { kind: "platform" };
        world.session = SESSION;
        expect(await run(s.good)).toEqual(refusal("not_signed_in"));
        world.me = null;
        expect(await run(s.good)).toEqual(refusal("not_signed_in"));
        expect(world.door).not.toHaveBeenCalled();
      });
      it("says it when the database refuses, never that it was saved", async () => {
        world.door.mockResolvedValue({ data: null, error: { code: "42501" } });
        expect(await run(s.good)).toEqual(refusal("not_allowed"));
        world.door.mockResolvedValue({ data: null, error: { hint: "something new" } });
        expect(await run(s.good)).toEqual(refusal("failed"));
      });
    });
  });
}

export interface Read {
  run: (input: never) => Promise<unknown>;
  fn: string;
  good: unknown;
  asks: Record<string, unknown>;
  /** Inputs that must not reach the database. */
  refuses: unknown[];
  /** What a person sees who may not read it. */
  nothing?: unknown;
}

export function describeReads(title: string, reads: Record<string, Read>) {
  describe(title, () => {
    it.each(Object.entries(reads))("%s reads as the signed-in person", async (_name, r) => {
      const nothing = r.nothing ?? null;
      expect(await r.run(r.good as never)).not.toEqual(nothing);
      expect(world.own).toHaveBeenCalledExactlyOnceWith(r.fn, r.asks);
      world.own.mockClear();
      for (const bad of r.refuses)
        expect(await r.run(bad as never), JSON.stringify(bad)).toEqual(nothing);
      expect(world.own).not.toHaveBeenCalled();
      world.own.mockResolvedValue({ data: null, error: { code: "42501" } });
      expect(await r.run(r.good as never)).toEqual(nothing);
      expect(world.door).not.toHaveBeenCalled();
    });
  });
}
