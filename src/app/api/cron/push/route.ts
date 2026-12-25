import { isScheduler } from "@/core/auth/cron";
import { siteOrigin } from "@/core/auth/request";
import { reply } from "@/core/auth/route";
import { sendWaitingEmails } from "@/modules/console/server/emails";
import { deliverDuePushes } from "@/modules/messaging/server/push";

// Scheduled push run for every company (DL-133). The bell's own check sends pushes while anyone
// is working; this run catches the rest (for example a pending lead entered by a phone that then
// went idle). vercel.json calls it every minute (audit MON-03, DL-5215); only a caller
// with CRON_SECRET may run it.
export async function GET(request: Request) {
  if (!isScheduler(request)) return reply({ error: "forbidden" }, 403);
  // The admin console's waiting emails go first: one that fails never holds up the pushes.
  const emails = await sendWaitingEmails(siteOrigin(request)).catch(() => 0);
  return reply({ sent: await deliverDuePushes(null), emails });
}
