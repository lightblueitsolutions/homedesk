import "server-only";
import { timingSafeEqual } from "node:crypto";

/** True only for a caller that sends CRON_SECRET, as Vercel's scheduler does. */
export function isScheduler(request: Request): boolean {
  const secret = process.env.CRON_SECRET;
  if (!secret) return false;
  const sent = Buffer.from(request.headers.get("authorization") ?? "");
  const want = Buffer.from(`Bearer ${secret}`);
  return sent.length === want.length && timingSafeEqual(sent, want);
}
