// Server-side brakes in front of the sign-in routes (re-review R1). Every password check costs
// about 45 ms of database CPU on purpose (bcrypt), so a flood of attempts must be slowed before it
// reaches the database, not only counted there. Two brakes, kept in this server instance's memory:
//   1. Per visitor address: at most 30 sign-in requests a minute. The database's own limit (20
//      failures in 15 minutes) still applies on top; this one also counts requests that succeed
//      or never reach the database.
//   2. Per server instance: at most 4 password checks at the same moment; up to 100 more wait their
//      turn, and beyond that the request is refused at once.
// Vercel runs several instances, so these are per-instance limits. The platform-wide limit is the
// Vercel firewall rule in docs/supabase-auth-settings.md.

export const ATTEMPTS_PER_MINUTE = 30;
export const PASSWORD_CHECKS_AT_ONCE = 4;
export const PASSWORD_CHECKS_WAITING = 100;

export class AttemptWindow {
  private readonly hits = new Map<string, number[]>();

  constructor(
    private readonly limit = ATTEMPTS_PER_MINUTE,
    private readonly windowMs = 60_000,
    private readonly now: () => number = Date.now,
  ) {}

  /** Records one attempt from this address; false when the address is over its limit. */
  allow(address: string | null): boolean {
    const key = address ?? "unknown";
    const t = this.now();
    const recent = (this.hits.get(key) ?? []).filter((h) => t - h < this.windowMs);
    if (recent.length >= this.limit) {
      this.hits.set(key, recent);
      return false;
    }
    recent.push(t);
    this.hits.set(key, recent);
    if (this.hits.size > 10_000) this.prune(t);
    return true;
  }

  private prune(t: number) {
    for (const [key, list] of this.hits) {
      if (!list.some((h) => t - h < this.windowMs)) this.hits.delete(key);
    }
  }
}

export class Gate {
  private running = 0;
  private readonly queue: Array<() => void> = [];

  constructor(
    private readonly atOnce = PASSWORD_CHECKS_AT_ONCE,
    private readonly waiting = PASSWORD_CHECKS_WAITING,
  ) {}

  /** Runs the work when a slot is free; null at once when too many are already waiting. */
  async run<T>(work: () => Promise<T>): Promise<T | null> {
    if (this.running >= this.atOnce) {
      if (this.queue.length >= this.waiting) return null;
      await new Promise<void>((resolve) => this.queue.push(resolve));
    } else {
      this.running++;
    }
    try {
      return await work();
    } finally {
      const next = this.queue.shift();
      if (next) next();
      else this.running--;
    }
  }
}

/** Shared by every sign-in route of this server instance. */
export const signInAttempts = new AttemptWindow();
export const passwordChecks = new Gate();

/**
 * Email codes asked for from one internet address: at most 10 in 5 minutes, on top of the
 * database's 3 per person in 5 minutes (standard 1.4 "also limit by IP", DL-2866).
 */
export const CODES_PER_ADDRESS = 10;
export const codeRequests = new AttemptWindow(CODES_PER_ADDRESS, 5 * 60_000);

/** The staff form's live username check: 60 a minute per internet address (standard 1.4). */
export const USERNAME_CHECKS_PER_MINUTE = 60;
export const usernameChecks = new AttemptWindow(USERNAME_CHECKS_PER_MINUTE);
