import "server-only";
import type { NodeClient } from "@sentry/nextjs";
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
  /** Standing problems due to be reported: "late:<job>", "push-setup" or "backup-setup". */
  notices: string[];
}
interface ProblemReport {
  message: string;
  fingerprint: string[];
}
export interface Accepted {
  failures: JobFailure[];
  notices: string[];
  /** True when nothing was refused (also when there was nothing to send). */
  all: boolean;
}

const list = <T>(v: unknown): T[] => (Array.isArray(v) ? (v as T[]) : []);

export function readJobHealth(data: unknown): JobHealth {
  const d = (data ?? {}) as Partial<JobHealth>;
  return { failures: list(d.failures), notices: list(d.notices) };
}

const failureReport = (f: JobFailure): ProblemReport => ({
  message: `Scheduled job failed: ${f.part ? `${f.job} / ${f.part}` : f.job} (${f.code})`,
  fingerprint: ["job-failed", f.job, f.part, f.code],
});

const SETUP: Record<string, string> = {
  "push-setup": "Push notifications are half set up: one key is missing or not valid",
  "backup-setup": "The nightly backup is not set up: a setting is missing or too short",
};
const noticeReport = (notice: string): ProblemReport => ({
  message: notice.startsWith("late:")
    ? `Scheduled job is late: ${notice.slice(5)}`
    : (SETUP[notice] ?? `Scheduled job check could not read the database (${notice})`),
  fingerprint: ["job-notice", notice.startsWith("late:") ? notice : (notice.split(":")[0] ?? "")],
});

/**
 * Sends the reports and says which ones Sentry accepted. Sentry's own flush() also answers "true"
 * when the server refused a report or could not be reached, so each answer's status is read.
 *
 * The reports go through their own client, with the app's settings but none of the add-ons: one of
 * them silently drops a report equal to the one before it, and a repeat here is meant (DL-5221).
 */
export async function sendJobHealth(health: JobHealth): Promise<Accepted> {
  const nothing = { failures: [], notices: [], all: false };
  if (!process.env.SENTRY_DSN) return nothing;
  const Sentry = await import("@sentry/nextjs");
  const settings = Sentry.getClient<NodeClient>()?.getOptions();
  if (!settings) return nothing;
  const client = new Sentry.NodeClient({ ...settings, integrations: [] });
  client.init();
  const took = new Set<string>();
  client.on("afterSendEvent", (event, answer) => {
    const status = answer?.statusCode ?? 0;
    if (event.event_id && status >= 200 && status < 300) took.add(event.event_id);
  });
  // One report for each different problem, however many companies or days it is recorded for.
  const ids = new Map<string, string>();
  const send = (r: ProblemReport) => {
    const known = ids.get(r.message);
    if (known) return known;
    const id = client.captureEvent({
      message: r.message,
      level: "error",
      fingerprint: r.fingerprint,
    });
    ids.set(r.message, id);
    return id;
  };
  const failures = health.failures.map((f) => ({ f, id: send(failureReport(f)) }));
  const notices = health.notices.map((n) => ({ n, id: send(noticeReport(n)) }));
  await client.close(8000);
  // The answer is announced just after the queue empties.
  await new Promise((done) => setTimeout(done, 50));
  return {
    failures: failures.filter((x) => took.has(x.id)).map((x) => x.f),
    notices: notices.filter((x) => took.has(x.id)).map((x) => x.n),
    all: [...ids.values()].every((id) => took.has(id)),
  };
}
