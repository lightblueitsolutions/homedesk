import "server-only";
// The backup's settings, all in the hosting settings (docs/runbook.md). Names only here.
import { MIN_PASSPHRASE, tidyPassphrase, type Openers } from "./seal";

interface Setup {
  databaseUrl: string;
  token: string;
  openers: Openers;
}

/** null when something is missing; the job check then reports "backup-setup" (DL-5233). */
export function backupSetup(env: Record<string, string | undefined> = process.env): Setup | null {
  const databaseUrl = env.POSTGRES_URL_NON_POOLING;
  const token = env.BLOB_READ_WRITE_TOKEN;
  const passphrase = tidyPassphrase(env.BACKUP_PASSPHRASE ?? "");
  if (!databaseUrl || !token || passphrase.length < MIN_PASSPHRASE) return null;
  const publicKeys = (env.BACKUP_PRACTICE_PUBLIC_KEY ?? "").split(",").filter(Boolean);
  return { databaseUrl, token, openers: { passphrase, publicKeys } };
}

/** Only the live site keeps backups, so only there is a missing setting a problem. */
export const backupSetupProblem = () =>
  process.env.VERCEL_ENV === "production" && backupSetup() === null;
