import { expect, test } from "@playwright/test";
import { signIn } from "../e2e/people";
import { sql } from "./helpers";

// Speed gate (slow-clicks audit step 11, LBIT SaaS standard 13.3 to 13.5, DL-2838).
// It also times ten renders of each page and fails when the slowest but one (p95) is over 500 ms.
// Counts the database trips one server render of each main page makes, as the signed-in person,
// and fails when a page goes over its limit, so HomeDesk cannot quietly become slow again. A "trip"
// is one request to the data API (as the person or as the server): each one starts with the same
// set_config statement, which the database counts in pg_stat_statements. The pages are fetched without a browser, so only the
// server's own work is counted (no bell, no timers). The acceptance project runs several test
// files at once and the database counts every trip, theirs too, so this file waits until it is
// alone: it measures only after the data API has been completely still for three seconds (the
// other files have finished or are between steps), counts a render only when the data API stays
// still for a second after it too, and needs two such counts that agree. A busy count is never
// used (DL-2838).

const TRIP = `select coalesce(sum(calls), 0)::bigint from extensions.pg_stat_statements
  where query like 'select set_config(''search_path'', $1, true), %request.jwt.claims%'`;

const trips = () => Number(sql(TRIP));
const pause = (ms: number) => new Promise((r) => setTimeout(r, ms));
/** How long the data API must be completely still before a measured render (other files done). */
const ALONE_MS = 3_000;
/** How long it must stay still after the render, so nothing else fell inside it. */
const AFTER_MS = 1_000;
/** The longest this file waits for the other acceptance files to finish. */
const WAIT_MS = 8 * 60_000;

/** Waits until the data API has made no trip for `ms`; returns the trip count then, or null. */
async function stillFor(ms: number, deadline: number): Promise<number | null> {
  let n = trips();
  let since = Date.now();
  while (Date.now() < deadline) {
    await pause(250);
    const m = trips();
    if (m !== n) {
      n = m;
      since = Date.now();
    } else if (Date.now() - since >= ms) return n;
  }
  return null;
}

/**
 * Each main page and the most data API trips one render of it may make: the count on 11 Dec 2026
 * plus two. A change that needs more trips raises its limit here on purpose, in review.
 * 19 Dec 2026 (DL-5100): the top bar's Quick Entry buttons add one read to every page for people
 * who may make first entries; /customers was at its limit, so it gets that one trip.
 */
const LIMITS: { path: string; as: "demo.owner" | "demo.manager" | "demo.field1"; max: number }[] = [
  { path: "/", as: "demo.owner", max: 37 },
  { path: "/jobs", as: "demo.manager", max: 25 },
  { path: "/customers", as: "demo.owner", max: 18 },
  { path: "/money/statement", as: "demo.manager", max: 18 },
  { path: "/field", as: "demo.field1", max: 10 },
];

/** Standard 13.5: a main screen's server time stays under 500 ms at p95. */
const MAX_MS = 500;

test.describe.configure({ mode: "serial" });
// Waiting for the other acceptance files to finish can take minutes (WAIT_MS); the checks
// themselves are unchanged.
test.setTimeout(WAIT_MS + 60_000);

test.describe("speed gate: data API trips per page", () => {
  for (const { path, as, max } of LIMITS) {
    test(`${path} as ${as} makes at most ${max} trips`, async ({ baseURL }) => {
      const jar = await signIn(baseURL!, as);
      const times: number[] = [];
      // One warm-up render, so one-time work (compiling, first connections) is not counted.
      let res = await jar.get(path, { maxRedirects: 0 });
      expect(res.status(), `${path} should render, not redirect`).toBe(200);
      // Only renders made while the data API was otherwise still are counted (see the note above),
      // and two counts must agree. A busy count is never used.
      const deadline = Date.now() + WAIT_MS;
      const counts: number[] = [];
      let used: number | null = null;
      while (used === null && Date.now() < deadline) {
        const before = await stillFor(ALONE_MS, deadline);
        if (before === null) break;
        const t0 = Date.now();
        res = await jar.get(path, { maxRedirects: 0 });
        const ms = Date.now() - t0;
        // The data API counts a statement when it finishes; give the last one a moment.
        await pause(300);
        const after = trips();
        await pause(AFTER_MS);
        if (trips() !== after) continue;
        times.push(ms);
        const n = after - before;
        if (counts.includes(n)) used = n;
        counts.push(n);
      }
      expect(
        used,
        `${path}: the data API was never still long enough to count (${counts.join(", ")})`,
      ).not.toBeNull();
      // Then the server time of more renders made while the data API was still, up to ten in all
      // (standard 13.5: p95 under 500 ms).
      while (times.length < 10 && Date.now() < deadline) {
        if ((await stillFor(AFTER_MS, deadline)) === null) break;
        const t = Date.now();
        await jar.get(path, { maxRedirects: 0 });
        times.push(Date.now() - t);
      }
      await jar.dispose();
      times.sort((a, b) => a - b);
      expect(times.length, `${path}: no render was timed in a quiet moment`).toBeGreaterThan(0);
      const p95 = times[Math.ceil(times.length * 0.95) - 1]!;
      const p50 = times[Math.floor(times.length / 2)]!;
      console.log(
        `speed gate ${path} as ${as}: ${used} trips, p50 ${p50} ms, p95 ${p95} ms, HTTP ${res.status()}`,
      );
      expect(res.status(), `${path} should render, not redirect`).toBe(200);
      expect(used, `${path} as ${as}: ${used} data API trips (limit ${max})`).toBeLessThanOrEqual(
        max,
      );
      expect(p95, `${path} as ${as}: p95 ${p95} ms (limit ${MAX_MS} ms)`).toBeLessThanOrEqual(
        MAX_MS,
      );
    });
  }
});
