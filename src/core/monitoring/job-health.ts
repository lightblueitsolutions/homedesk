import "server-only";
// Turns what the database knows about failed and late scheduled jobs into Sentry reports
// (audit MON-02, DL-5213). Job names and error codes only; the error message never leaves the
// database. One Sentry issue per job, part and code, so a repeating failure alerts once.

export interface JobFailure {
  id: string;
  job: string;
  part: string;
  code: string;
  times: number;
}
export interface JobHealth {
  failures: JobFailure[];
  late: { job: string; last_good_at: string | null }[];
}
export interface ProblemReport {
  message: string;
  fingerprint: string[];
}

const list = <T>(v: unknown): T[] => (Array.isArray(v) ? (v as T[]) : []);

export function readJobHealth(data: unknown): JobHealth {
  const d = (data ?? {}) as Partial<JobHealth>;
  return { failures: list(d.failures), late: list(d.late) };
}

export function problemReports(health: JobHealth): ProblemReport[] {
  return [
    ...health.failures.map((f) => {
      const name = f.part ? `${f.job} / ${f.part}` : f.job;
      return {
        message: `Scheduled job failed: ${name} (${f.code})`,
        fingerprint: ["job-failed", f.job, f.part, f.code],
      };
    }),
    ...health.late.map((l) => ({
      message: `Scheduled job is late: ${l.job}`,
      fingerprint: ["job-late", l.job],
    })),
  ];
}

/** Sends the reports. False when Sentry is off or did not take them in time. */
export async function sendProblemReports(reports: ProblemReport[]): Promise<boolean> {
  if (!process.env.SENTRY_DSN) return false;
  if (!reports.length) return true;
  const Sentry = await import("@sentry/nextjs");
  for (const r of reports)
    Sentry.captureMessage(r.message, { level: "error", fingerprint: r.fingerprint });
  return Sentry.flush(5000);
}
