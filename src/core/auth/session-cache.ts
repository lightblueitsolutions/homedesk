/**
 * The gatekeeper's short memory of live sessions (slow-clicks audit step 3, DL-2834).
 *
 * The gatekeeper (src/proxy.ts) asked the database "is this session still live?" before every
 * request, including every click inside the app, every prefetch and every bell check. Now, for
 * those in-app requests only, a "live" answer is remembered for up to one minute per session on
 * each server. What is never taken from memory:
 *   - a full page load (typing an address, reload, a link from outside): always asked afresh, so
 *     sign-out everywhere, a locked account or a paused company show their reason at once there;
 *   - any save (every method but GET and HEAD);
 *   - any answer but "live" (waiting for a code, ended, idle, unknown) is never remembered;
 *   - the idle limit: a remembered answer ends no later than the moment the session would turn idle.
 * The catch: after a sign-out elsewhere, a lock or a pause, an open screen can keep moving between
 * pages for up to a minute; every page and route still checks the person again on the server, and
 * the database refuses every row at once, so nothing new is shown.
 */

export const SESSION_MEMORY_MS = 60_000;
const MAX_ENTRIES = 5_000;

export interface LiveState {
  status: "live";
  kind?: "staff" | "platform";
  modules_off?: string[];
  export_only?: boolean;
  last_seen_at?: string | null;
  idle_minutes?: number | null;
}

interface Entry {
  until: number;
  state: LiveState;
}

const memory = new Map<string, Entry>();

/** True for requests that may use a remembered answer: in-app GETs (clicks, prefetches, polls). */
export function mayUseMemory(req: {
  method: string;
  headers: { get(name: string): string | null };
  isApi: boolean;
}): boolean {
  if (req.method !== "GET" && req.method !== "HEAD") return false;
  // In-app navigation and prefetch: Next.js sends RSC: 1 (or a prefetch header).
  if (req.headers.get("rsc") === "1" || req.headers.get("next-router-prefetch")) return true;
  // The screens' own background reads (bell, boards) go to /api with fetch, never as a document.
  if (req.isApi && req.headers.get("sec-fetch-dest") !== "document") return true;
  return false;
}

/** The key: the HomeDesk session id and the signed-in user, both from the verified sign-in token. */
export function memoryKey(claims: { sub?: unknown; session_id?: unknown } | null | undefined) {
  const sub = typeof claims?.sub === "string" ? claims.sub : "";
  const sid = typeof claims?.session_id === "string" ? claims.session_id : "";
  return sub && sid ? `${sid}:${sub}` : null;
}

export function recall(key: string, now = Date.now()): LiveState | null {
  const e = memory.get(key);
  if (!e) return null;
  if (now >= e.until) {
    memory.delete(key);
    return null;
  }
  return e.state;
}

/** Remembers a live answer until a minute from now or the idle moment, whichever comes first. */
export function remember(key: string, state: { status: string }, now = Date.now()): void {
  if (state.status !== "live") {
    memory.delete(key);
    return;
  }
  const s = state as LiveState;
  let until = now + SESSION_MEMORY_MS;
  if (s.last_seen_at && typeof s.idle_minutes === "number") {
    const idleAt = Date.parse(s.last_seen_at) + s.idle_minutes * 60_000;
    if (Number.isFinite(idleAt)) until = Math.min(until, idleAt);
  } else {
    // Without the idle facts the answer is not remembered at all.
    return;
  }
  if (until <= now) return;
  memory.set(key, { until, state: s });
  if (memory.size > MAX_ENTRIES) memory.delete(memory.keys().next().value!);
}

export function forget(key: string): void {
  memory.delete(key);
}

/** For tests. */
export function clearMemory(): void {
  memory.clear();
}
