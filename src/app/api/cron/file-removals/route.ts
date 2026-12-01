import { timingSafeEqual } from "node:crypto";
import { reply } from "@/core/auth/route";
import { serverKeyClient } from "@/core/auth/supabase";
import { processFileRemovals, type SupabaseLike } from "@/modules/customers/data/supabase";
import { processCompanyFileRemovals } from "@/modules/platform/server/storage-removals";

// Scheduled job (vercel.json): retries every stored file still waiting to be deleted after a
// customer's details were removed (DL-053), and the files of removed companies (DL-1534). Only Vercel's scheduler, which sends CRON_SECRET, may
// call it. Uses the server key because no one is signed in; it touches only queued files.
// Company file removal works in batches for up to about 40 seconds of the run (review S3-5).
export const maxDuration = 60;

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
  const companies = await processCompanyFileRemovals(
    serverKeyClient() as unknown as Parameters<typeof processCompanyFileRemovals>[0],
    { budgetMs: 40_000 },
  );
  return reply({
    waiting: waiting.length,
    failed: waiting.filter((w) => w.status === "failed").length,
    companyFilesRemoved: companies.removed,
    companyFilesFailed: companies.failed,
  });
}
