import { reportTags } from "./sentry-options";

/** Puts the labels of the signed-in person on every browser report. Fetched only when Sentry is on. */
export async function setReportTags(input: { tenantId: string; role: string }): Promise<void> {
  const Sentry = await import("@sentry/nextjs");
  Sentry.setTags(reportTags(input));
}
