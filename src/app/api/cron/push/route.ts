import { isScheduler } from "@/core/auth/cron";
import { siteOrigin } from "@/core/auth/request";
import { reply } from "@/core/auth/route";
import { serverKeyClient } from "@/core/auth/supabase";
import { sendWaitingEmails } from "@/modules/console/server/emails";
import { deliverDueAlerts } from "@/modules/messaging/server/dispatch";
import { runReportFiles } from "@/modules/reports/server/make";

// A long report file may be made here (DL-5827). Two runs never make the same file.
export const maxDuration = 300;

// The one every-minute run for every company (DL-133). The bell's own check sends pushes while
// anyone is working; this run catches the rest (for example a pending lead entered by a phone that
// then went idle). Beside the pushes it makes the report files nobody is making and removes the
// ones that have ended. vercel.json calls it every minute (audit MON-03, DL-5215); only a caller
// with CRON_SECRET may run it.
export async function GET(request: Request) {
  if (!isScheduler(request)) return reply({ error: "forbidden" }, 403);
  // Side by side: push and alert emails (standard 6.1 §11.1, DL-3526) and the admin console's waiting
  // emails. Neither holds up the other, slow or failing.
  const [out, consoleEmails] = await Promise.all([
    deliverDueAlerts(null),
    sendWaitingEmails(siteOrigin(request)).catch(() => 0),
  ]);
  // Then the report files: they take the most memory and time, and an alert that was taken is never
  // sent again, so all of them are out before a file is started (DL-5855).
  const files = await reportFiles();
  return reply({ sent: out.push, emails: out.email + consoleEmails, files });
}

async function reportFiles() {
  try {
    return await runReportFiles(serverKeyClient());
  } catch (e) {
    console.error("report files run failed", e);
    return null;
  }
}
