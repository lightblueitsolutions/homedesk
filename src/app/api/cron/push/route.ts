import { timingSafeEqual } from "node:crypto";
import { reply } from "@/core/auth/route";
import { deliverDuePushes } from "@/modules/messaging/server/push";

// Scheduled push run for every company (DL-133). The bell's own check sends pushes while anyone
// is working; this run catches the rest (for example a pending lead entered by a phone that then
// went idle). Only a caller with CRON_SECRET may run it. Vercel's free plan runs schedules once a
// day only, so a frequent schedule is a pre-pilot item (database schedule or a paid plan).
export async function GET(request: Request) {
  const secret = process.env.CRON_SECRET;
  const sent = request.headers.get("authorization") ?? "";
  const want = `Bearer ${secret ?? ""}`;
  if (
    !secret ||
    sent.length !== want.length ||
    !timingSafeEqual(Buffer.from(sent), Buffer.from(want))
  )
    return reply({ error: "forbidden" }, 403);
  return reply({ sent: await deliverDuePushes(null) });
}
