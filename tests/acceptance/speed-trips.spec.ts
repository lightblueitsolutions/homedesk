import { expect, test } from "@playwright/test";
import { signIn } from "../e2e/people";
import { sql } from "./helpers";

// Speed gate (slow-clicks audit step 11, LBIT SaaS standard 13.3 to 13.5, DL-2838).
// It also times ten renders of each page and fails when the slowest but one (p95) is over 500 ms.
// Counts the database trips one server render of each main page makes, as the signed-in person,
// and fails when a page goes over its limit, so HomeDesk cannot quietly become slow again. A "trip"
// is one request to the data API (as the person or as the server): each one starts with the same
// set_config statement, which the database counts in pg_stat_statements. The pages are fetched without a browser, so only the
// server's own work is counted (no bell, no timers). Runs in the acceptance project, after every
// gate, one test at a time, so nothing else is talking to the data API meanwhile.

const TRIP = `select coalesce(sum(calls), 0)::bigint from extensions.pg_stat_statements
  where query like 'select set_config(''search_path'', $1, true), %request.jwt.claims%'`;

const trips = () => Number(sql(TRIP));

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

test.describe("speed gate: data API trips per page", () => {
  for (const { path, as, max } of LIMITS) {
    test(`${path} as ${as} makes at most ${max} trips`, async ({ baseURL }) => {
      const jar = await signIn(baseURL!, as);
      // One warm-up render, so one-time work (compiling, first connections) is not counted.
      await jar.get(path, { maxRedirects: 0 });
      const before = trips();
      const t0 = Date.now();
      const res = await jar.get(path, { maxRedirects: 0 });
      const ms = Date.now() - t0;
      // The data API counts a statement when it finishes; give the last one a moment.
      await new Promise((r) => setTimeout(r, 300));
      const used = trips() - before;
      // Then the server time of ten more renders, one after another (standard 13.5: p95 under 500 ms).
      const times: number[] = [ms];
      for (let i = 0; i < 9; i += 1) {
        const t = Date.now();
        await jar.get(path, { maxRedirects: 0 });
        times.push(Date.now() - t);
      }
      await jar.dispose();
      times.sort((a, b) => a - b);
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
