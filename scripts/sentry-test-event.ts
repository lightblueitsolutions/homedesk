// Proves that error reports reach Sentry, with HomeDesk's own privacy scrubbing applied.
// Run:  SENTRY_DSN=... node --experimental-strip-types scripts/sentry-test-event.ts
// The DSN is read from the environment only; it is never printed. The test error carries a fake
// phone number and email so the result in Sentry also shows that scrubbing works: both must
// appear as [number] and [email]. There is no web route for this, so nothing in the app needs
// locking afterwards.
import * as Sentry from "@sentry/node";
// Loaded by path so Node can run this file directly (type stripping needs the .ts ending).
const optionsPath = "../src/core/monitoring/sentry-options.ts";
const { reportTags, sentryOptions } = (await import(
  optionsPath
)) as typeof import("../src/core/monitoring/sentry-options");

const dsn = process.env.SENTRY_DSN;
if (!dsn) {
  console.error("SENTRY_DSN is not set: nothing sent.");
  process.exit(1);
}
const opts = sentryOptions(dsn);
Sentry.init({ ...opts, environment: process.env.SENTRY_ENVIRONMENT ?? "development" });
Sentry.setTags(reportTags({ tenantId: "00000000-0000-0000-0000-000000000000", role: "owner" }));
const id = Sentry.captureException(
  new Error("HomeDesk Sentry test: customer +91 98765 43210 asha@example.com (ignore)"),
);
await Sentry.flush(5000);
console.log(`Sent test report ${id}.`);
