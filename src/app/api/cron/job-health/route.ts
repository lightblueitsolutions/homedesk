import { isScheduler } from "@/core/auth/cron";
import { reply } from "@/core/auth/route";
import { serverKeyClient } from "@/core/auth/supabase";
import {
  problemReports,
  readJobHealth,
  sendProblemReports,
  type ProblemReport,
} from "@/core/monitoring/job-health";
import { pushSetupProblem } from "@/modules/messaging/server/push";

// Every 15 minutes (vercel.json): sends failed and late scheduled jobs, and half-finished push
// settings, to Sentry (audit MON-02 and MON-03, DL-5213). Only Vercel's scheduler may call it. Uses
// the server key because no one is signed in; it reads job names and codes, no company's records.
export const maxDuration = 30;

export async function GET(request: Request) {
  if (!isScheduler(request)) return reply({ error: "forbidden" }, 403);
  const db = serverKeyClient();
  const { data, error } = await db.rpc("job_health_report");
  const health = readJobHealth(data);
  const reports: ProblemReport[] = problemReports(health);
  if (error)
    reports.push({
      message: `Scheduled job check could not read the database (${error.code || "no code"})`,
      fingerprint: ["job-check-failed"],
    });
  if (pushSetupProblem())
    reports.push({
      message: "Push notifications are half set up: one key is missing or not valid",
      fingerprint: ["push-setup"],
    });
  const sent = await sendProblemReports(reports);
  // Only what Sentry took is marked; the rest goes out on the next run.
  if (sent && health.failures.length)
    await db.rpc("job_failures_reported", {
      p_rows: health.failures.map(({ id, times }) => ({ id, times })),
    });
  return reply(
    { failures: health.failures.length, late: health.late.length, sent },
    error ? 500 : 200,
  );
}
