import { timingSafeEqual } from "node:crypto";
import { reply } from "@/core/auth/route";
import { serverKeyClient } from "@/core/auth/supabase";
import { processFileRemovals, type SupabaseLike } from "@/modules/customers/data/supabase";

// Scheduled job (vercel.json): retries every stored file still waiting to be deleted after a
// customer's details were removed (DL-053). Only Vercel's scheduler, which sends CRON_SECRET, may
// call it. Uses the server key because no one is signed in; it touches only queued files.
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
  const waiting = await processFileRemovals(serverKeyClient() as unknown as SupabaseLike, null);
  return reply({
    waiting: waiting.length,
    failed: waiting.filter((w) => w.status === "failed").length,
  });
}
