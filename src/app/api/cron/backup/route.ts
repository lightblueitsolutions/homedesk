import { isScheduler } from "@/core/auth/cron";
import { reply } from "@/core/auth/route";
import { serverKeyClient } from "@/core/auth/supabase";
import { lastNight, runBackup } from "@/core/backup/run";
import { backupSetup } from "@/core/backup/setup";
import { blobStore } from "@/core/backup/store";

// The nightly encrypted backup of the database and stored files (audit DATA-01, DL-5230), from 02:00
// India time. Called every hour (vercel.json) so that a failed night is tried again; it does nothing
// once the night has a good backup. Only Vercel's scheduler may call it. A failure is thrown, so it
// reaches the error reports at once; no good night in 26 hours is found by the job check.
export const maxDuration = 800;
const FILES_UNTIL_MS = 600_000;

export async function GET(request: Request) {
  if (!isScheduler(request)) return reply({ error: "forbidden" }, 403);
  const setup = backupSetup();
  if (!setup) return reply({ error: "backup_not_set_up" }, 503);
  const done = await runBackup({
    databaseUrl: setup.databaseUrl,
    project: new URL(process.env.NEXT_PUBLIC_SUPABASE_URL ?? "").host,
    files: serverKeyClient(),
    store: blobStore(setup.token),
    openers: setup.openers,
    until: Date.now() + FILES_UNTIL_MS,
    tonight: lastNight(new Date()),
  });
  if (!done) return reply({ done: true });
  // Thrown, so it is reported at once like any other failure; the next hour takes what is left.
  if (!done.ok) throw new Error(`Nightly backup: ${done.filesWaiting} stored files not copied yet`);
  return reply({ ...done });
}
