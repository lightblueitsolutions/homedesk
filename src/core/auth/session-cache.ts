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
 *   - the idle limit: a remembered answer ends no later than the moment the session would turn idle;
 *   - the 7-day limit: nor later than the moment the session ends (DL-2867);
 *   - a second step the session will owe: nor later than the moment it does (DL-5943);
 *   - the pages of switchable modules (the gatekeeper alone closes them when a module is off);
 *   - sessions of a company that is not active, and the Owner's download-only session.
 * The catch: after a sign-out elsewhere, a lock, a disable or a pause, an open screen can keep
 * moving between pages for up to a minute; every page and route still checks the session on the
 * server and the database refuses every row, so nothing is shown or saved. One case is not backed
 * by the database: when a company is scheduled for removal, its Owner (who may see everything in
 * it) can keep moving between pages for up to a minute before the screen narrows to the download.
 */

export const SESSION_MEMORY_MS = 60_000;
const MAX_ENTRIES = 5_000;

export interface LiveState {
  status: "live";
  kind?: "staff" | "platform";
  modules_off?: string[];
  export_only?: boolean;
  company_status?: string | null;
  last_seen_at?: string | null;
  idle_minutes?: number | null;
  /** The 7-day end of the session (standard 5.5); null for an AI assistant's connection. */
  expires_at?: string | null;
  /** From this moment the session owes a second step (standard 8.1 §5.7, DL-5943). */
  second_step_due_at?: string | null;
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
  /** The page belongs to a switchable module (Leads, Dashboard, Appointments, Loyalty pages). */
  switchable?: boolean;
}): boolean {
  // A switchable module's pages are closed by the gatekeeper alone when the module is off, so they
  // are always asked afresh (independent review B1).
  if (req.switchable) return false;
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
export function remember(
  key: string,
  state: { status: string } & Partial<Omit<LiveState, "status">>,
  now = Date.now(),
): void {
  if (state.status !== "live") {
    memory.delete(key);
    return;
  }
  const s = state as LiveState;
  // Only an ordinary session of a company in good standing is remembered: a read-only, paused or
  // removal-bound company, and the Owner's download-only session, are always asked afresh.
  if (s.export_only || (s.company_status != null && s.company_status !== "active")) {
    memory.delete(key);
    return;
  }
  let until = now + SESSION_MEMORY_MS;
  if (s.last_seen_at && typeof s.idle_minutes === "number") {
    const idleAt = Date.parse(s.last_seen_at) + s.idle_minutes * 60_000;
    if (Number.isFinite(idleAt)) until = Math.min(until, idleAt);
  } else {
    // Without the idle facts the answer is not remembered at all.
    return;
  }
  for (const at of [s.expires_at, s.second_step_due_at]) {
    const end = at ? Date.parse(at) : NaN;
    if (Number.isFinite(end)) until = Math.min(until, end);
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
