import { expect, test } from "@playwright/test";
import { signIn } from "../e2e/people";
import { sql } from "./helpers";

// Speed gate (slow-clicks audit step 11, LBIT SaaS standard 13.3 to 13.5, DL-2838).
// It also times ten renders of each page and fails when the slowest but one (p95) is over 500 ms.
// Counts the database trips one server render of each main page makes, as the signed-in person,
// and fails when a page goes over its limit, so HomeDesk cannot quietly become slow again. A "trip"
// is one request to the data API (as the person or as the server): each one starts with the same
// set_config statement, which the database counts in pg_stat_statements. The pages are fetched without a browser, so only the
// server's own work is counted (no bell, no timers). The acceptance project runs several tests at
// once, and the database counts every trip, theirs too: so a render is only counted when the data
// API was quiet just before and just after it, and the lowest of three such counts is kept. Other
// tests can only add trips, never take them away (DL-2838).

const TRIP = `select coalesce(sum(calls), 0)::bigint from extensions.pg_stat_statements
  where query like 'select set_config(''search_path'', $1, true), %request.jwt.claims%'`;

const trips = () => Number(sql(TRIP));
const pause = (ms: number) => new Promise((r) => setTimeout(r, ms));
/** How long the data API must stay still around a measured render. */
const QUIET_MS = 400;

/**
 * Each main page and the most data API trips one render of it may make: the count on 11 Dec 2026
 * plus two. A change that needs more trips raises its limit here on purpose, in review.
 */
const LIMITS: { path: string; as: "demo.owner" | "demo.manager" | "demo.field1"; max: number }[] = [
  { path: "/", as: "demo.owner", max: 37 },
  { path: "/jobs", as: "demo.manager", max: 25 },
  { path: "/customers", as: "demo.owner", max: 17 },
  { path: "/money/statement", as: "demo.manager", max: 18 },
  { path: "/field", as: "demo.field1", max: 10 },
];

/** Standard 13.5: a main screen's server time stays under 500 ms at p95. */
const MAX_MS = 500;

test.describe.configure({ mode: "serial" });
// Waiting for quiet moments takes time while other tests run: at most 40 s of samples and 20 s of
// timing per page, so each page gets 90 s (the checks themselves are unchanged).
test.setTimeout(90_000);

test.describe("speed gate: data API trips per page", () => {
  for (const { path, as, max } of LIMITS) {
    test(`${path} as ${as} makes at most ${max} trips`, async ({ baseURL }) => {
      const jar = await signIn(baseURL!, as);
      const times: number[] = [];
      // One warm-up render, so one-time work (compiling, first connections) is not counted.
      let res = await jar.get(path, { maxRedirects: 0 });
      expect(res.status(), `${path} should render, not redirect`).toBe(200);
      // Clean samples only: the data API was quiet for a moment just before and just after the
      // render, so no other test's trips fell inside it. Three clean samples (or whatever came in 40
      // seconds), and the lowest count is kept (see the note above).
      const quiet = async () => {
        const n = trips();
        await pause(QUIET_MS);
        return trips() === n ? n : null;
      };
      const clean: number[] = [];
      const dirty: number[] = [];
      const until = Date.now() + 40_000;
      while (clean.length < 3 && Date.now() < until) {
        const before = await quiet();
        const t0 = Date.now();
        res = await jar.get(path, { maxRedirects: 0 });
        const ms = Date.now() - t0;
        // The data API counts a statement when it finishes; give the last one a moment.
        await pause(300);
        const after = trips();
        const settled = await quiet();
        if (before !== null && settled === after) {
          clean.push(after - before);
          times.push(ms);
        } else dirty.push(after - (before ?? after));
      }
      const used = Math.min(...(clean.length ? clean : dirty));
      // Then the server time of more renders made in quiet moments, up to ten in all (standard
      // 13.5: p95 under 500 ms). A render that other tests' traffic ran into is not timed.
      while (times.length < 10 && Date.now() < until + 20_000) {
        const before = await quiet();
        const t = Date.now();
        await jar.get(path, { maxRedirects: 0 });
        if (before !== null) times.push(Date.now() - t);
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
