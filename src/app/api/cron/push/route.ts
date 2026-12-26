import { isScheduler } from "@/core/auth/cron";
import { siteOrigin } from "@/core/auth/request";
import { reply } from "@/core/auth/route";
import { sendWaitingEmails } from "@/modules/console/server/emails";
import { deliverDueAlerts } from "@/modules/messaging/server/dispatch";

// Scheduled push run for every company (DL-133). The bell's own check sends pushes while anyone
// is working; this run catches the rest (for example a pending lead entered by a phone that then
// went idle). vercel.json calls it every minute (audit MON-03, DL-5215); only a caller
// with CRON_SECRET may run it.
export async function GET(request: Request) {
  if (!isScheduler(request)) return reply({ error: "forbidden" }, 403);
  // All at once: push and alert emails (standard 6.1 §11.1, DL-3526), and the admin console's waiting
  // emails, which never hold up the others, slow or failing.
  const [out, consoleEmails] = await Promise.all([
    deliverDueAlerts(null),
    sendWaitingEmails(siteOrigin(request)).catch(() => 0),
  ]);
  return reply({ sent: out.push, emails: out.email + consoleEmails });
}
