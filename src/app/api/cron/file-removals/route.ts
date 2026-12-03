import { timingSafeEqual } from "node:crypto";
import { reply } from "@/core/auth/route";
import { serverKeyClient } from "@/core/auth/supabase";
import { processFileRemovals, type SupabaseLike } from "@/modules/customers/data/supabase";
import { processCompanyFileRemovals } from "@/modules/platform/server/storage-removals";

// Scheduled job (vercel.json): retries every stored file still waiting to be deleted after a
// customer's details were removed (DL-053), and the files of removed companies (DL-1534). Only Vercel's scheduler, which sends CRON_SECRET, may
// call it. Uses the server key because no one is signed in; it touches only queued files.
// Vercel stops a function after maxDuration seconds; both loops together stop well before that.
// Customer and retention file removal gets up to 20 seconds, company file removal (review S3-5)
// the rest of a 40-second budget.
export const maxDuration = 60;
const TIME_BUDGET_MS = 40_000;
const FILE_BUDGET_MS = 20_000;
const MAX_ROUNDS = 25;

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
  // One batch is 200 files. The nightly retention clean-up can queue many more, so batches run one
  // after another until the queue is empty, only failures are left, or the time budget is used
  // (review S1 of step 16). Customer removals (DL-053) are always taken first.
  const client = serverKeyClient() as unknown as SupabaseLike;
  const started = Date.now();
  let rounds = 0;
  let waiting: Awaited<ReturnType<typeof processFileRemovals>> = [];
  do {
    waiting = await processFileRemovals(client, null);
    rounds += 1;
  } while (
    waiting.some((w) => w.status !== "failed") &&
    rounds < MAX_ROUNDS &&
    Date.now() - started < FILE_BUDGET_MS
  );
  const companies = await processCompanyFileRemovals(
    serverKeyClient() as unknown as Parameters<typeof processCompanyFileRemovals>[0],
    { budgetMs: Math.max(5_000, TIME_BUDGET_MS - (Date.now() - started)) },
  );
  return reply({
    rounds,
    waiting: waiting.length,
    failed: waiting.filter((w) => w.status === "failed").length,
    companyFilesRemoved: companies.removed,
    companyFilesFailed: companies.failed,
  });
}
