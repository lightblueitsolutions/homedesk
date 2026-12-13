import "server-only";
import { reportTags } from "./sentry-options";

/**
 * Labels this request's error reports with the company's internal id and the person's role
 * (never a name, email or phone). Does nothing, and loads nothing, when Sentry is off.
 */
export async function tagServerReports(input: {
  tenantId?: string | null;
  role?: string | null;
}): Promise<void> {
  if (!process.env.SENTRY_DSN) return;
  try {
    const Sentry = await import("@sentry/nextjs");
    Sentry.getIsolationScope().setTags(reportTags(input));
  } catch {
    // Reports are a helper; a failure here must never stop the page.
  }
}
