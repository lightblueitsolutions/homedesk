import { isScheduler } from "@/core/auth/cron";
import { reply } from "@/core/auth/route";
import { serverKeyClient } from "@/core/auth/supabase";
import { backupSetupProblem } from "@/core/backup/setup";
import { readJobHealth, sendJobHealth } from "@/core/monitoring/job-health";
import { pushSetupProblem } from "@/modules/messaging/server/push";

// Every 15 minutes (vercel.json): sends failed and late scheduled jobs, and half-finished push
// or backup settings, to Sentry (audit MON-02 and MON-03, DL-5213). Only Vercel's scheduler may call it. Uses
// the server key because no one is signed in; it reads job names and codes, no company's records.
export const maxDuration = 30;

export async function GET(request: Request) {
  if (!isScheduler(request)) return reply({ error: "forbidden" }, 403);
  const db = serverKeyClient();
  const { data, error } = await db.rpc("job_health_report", {
    p_notices: [
      ...(pushSetupProblem() ? ["push-setup"] : []),
      ...(backupSetupProblem() ? ["backup-setup"] : []),
    ],
  });
  if (error) {
    await sendJobHealth({ failures: [], notices: [`unreadable:${error.code || "no code"}`] });
    return reply({ error: "unreadable" }, 500);
  }
  const health = readJobHealth(data);
  const accepted = await sendJobHealth(health);
  // Only what Sentry accepted is marked; the rest goes out on the next run.
  const marked = await db.rpc("job_health_reported", {
    p_failures: accepted.failures.map(({ id, times }) => ({ id, times })),
    p_notices: accepted.notices,
    p_all: accepted.all,
  });
  return reply(
    {
      failures: health.failures.length,
      notices: health.notices.length,
      sent: accepted.all,
    },
    marked.error ? 500 : 200,
  );
}
