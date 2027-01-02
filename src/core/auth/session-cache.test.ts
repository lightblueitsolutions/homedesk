import { beforeEach, describe, expect, it } from "vitest";
import {
  SESSION_MEMORY_MS,
  clearMemory,
  forget,
  mayUseMemory,
  memoryKey,
  recall,
  remember,
} from "./session-cache";

const h = (o: Record<string, string>) => ({ get: (n: string) => o[n.toLowerCase()] ?? null });
const live = (lastSeen: number, idleMinutes = 30) => ({
  status: "live" as const,
  kind: "staff" as const,
  last_seen_at: new Date(lastSeen).toISOString(),
  idle_minutes: idleMinutes,
});

describe("gatekeeper session memory (DL-2834)", () => {
  beforeEach(() => clearMemory());

  it("is used only for in-app GETs: clicks, prefetches and background reads", () => {
    expect(mayUseMemory({ method: "GET", headers: h({ rsc: "1" }), isApi: false })).toBe(true);
    expect(
      mayUseMemory({ method: "GET", headers: h({ "next-router-prefetch": "1" }), isApi: false }),
    ).toBe(true);
    expect(
      mayUseMemory({ method: "GET", headers: h({ "sec-fetch-dest": "empty" }), isApi: true }),
    ).toBe(true);
  });

  it("is never used for full page loads or saves", () => {
    expect(mayUseMemory({ method: "GET", headers: h({}), isApi: false })).toBe(false);
    expect(
      mayUseMemory({ method: "GET", headers: h({ "sec-fetch-dest": "document" }), isApi: true }),
    ).toBe(false);
    for (const method of ["POST", "PUT", "PATCH", "DELETE"]) {
      expect(mayUseMemory({ method, headers: h({ rsc: "1" }), isApi: false })).toBe(false);
      expect(mayUseMemory({ method, headers: h({}), isApi: true })).toBe(false);
    }
  });

  it("is never used for the pages of switchable modules", () => {
    expect(
      mayUseMemory({ method: "GET", headers: h({ rsc: "1" }), isApi: false, switchable: true }),
    ).toBe(false);
  });

  it("never remembers a company that is not active, or a download-only session", () => {
    const now = 1_000_000_000_000;
    for (const company_status of ["read_only", "suspended", "scheduled_for_removal", "removed"]) {
      remember("k", { ...live(now), company_status }, now);
      expect(recall("k", now)).toBeNull();
    }
    remember("k", { ...live(now), export_only: true }, now);
    expect(recall("k", now)).toBeNull();
    remember("k", { ...live(now), company_status: "active" }, now);
    expect(recall("k", now)?.status).toBe("live");
    remember("p", { ...live(now), company_status: null, kind: "platform" }, now);
    expect(recall("p", now)?.status).toBe("live");
  });

  it("needs both the session id and the user from the token", () => {
    expect(memoryKey({ sub: "u", session_id: "s" })).toBe("s:u");
    expect(memoryKey({ sub: "u" })).toBeNull();
    expect(memoryKey({ session_id: "s" })).toBeNull();
    expect(memoryKey(null)).toBeNull();
  });

  it("remembers a live answer for at most a minute", () => {
    const now = 1_000_000_000_000;
    remember("k", live(now), now);
    expect(recall("k", now + SESSION_MEMORY_MS - 1)?.status).toBe("live");
    expect(recall("k", now + SESSION_MEMORY_MS)).toBeNull();
  });

  it("never past the moment the session turns idle", () => {
    const now = 1_000_000_000_000;
    // Last seen 29.5 minutes ago with a 30-minute limit: idle in 30 seconds.
    remember("k", live(now - 29.5 * 60_000), now);
    expect(recall("k", now + 29_000)?.status).toBe("live");
    expect(recall("k", now + 30_000)).toBeNull();
    // Already idle: not remembered at all.
    remember("j", live(now - 31 * 60_000), now);
    expect(recall("j", now)).toBeNull();
  });

  it("never remembers any answer but live, and forgets on one", () => {
    const now = 1_000_000_000_000;
    remember("k", live(now), now);
    for (const status of ["needs_code", "needs_password", "expired", "ended", "idle", "unknown"]) {
      remember("k", { status }, now);
      expect(recall("k", now)).toBeNull();
      remember("k", live(now), now);
    }
    forget("k");
    expect(recall("k", now)).toBeNull();
  });

  it("does not remember a live answer without its idle facts", () => {
    remember("k", { status: "live" }, 1);
    expect(recall("k", 1)).toBeNull();
  });

  it("never remembers past the session's 7-day end (standard 5.5)", () => {
    const now = 1_000_000_000_000;
    remember("k", { ...live(now), expires_at: new Date(now + 10_000).toISOString() }, now);
    expect(recall("k", now + 5_000)).not.toBeNull();
    expect(recall("k", now + 10_000)).toBeNull();
    remember("j", { ...live(now), expires_at: new Date(now - 1).toISOString() }, now);
    expect(recall("j", now)).toBeNull();
  });

  it("keeps each session apart", () => {
    const now = 1_000_000_000_000;
    remember("s1:u1", live(now), now);
    expect(recall("s2:u1", now)).toBeNull();
    expect(recall("s1:u2", now)).toBeNull();
  });
});

// Standard 8.1 §5.7 (DL-5943): the remembered answer includes the second step the session will owe.
describe("a session that will owe a second step", () => {
  it("is remembered no longer than until that moment", () => {
    clearMemory();
    const now = 1_000_000_000_000;
    remember("k", { ...live(now), second_step_due_at: new Date(now + 5_000).toISOString() }, now);
    expect(recall("k", now + 4_000)?.status).toBe("live");
    expect(recall("k", now + 5_000)).toBeNull();
    remember("k", { ...live(now), second_step_due_at: new Date(now - 1).toISOString() }, now);
    expect(recall("k", now)).toBeNull();
  });
});
