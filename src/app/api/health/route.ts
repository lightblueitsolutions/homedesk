import { serverKeyClient } from "@/core/auth/supabase";

// For the outside uptime check (audit MON-01, DL-5214): 200 when the database answers, its scheduler
// runs and the failure reports still go out; 503 otherwise. Says which part is down and nothing
// else. The answer is kept for 20 seconds so that anyone calling it often never loads the database.
type Health = { ok: boolean; database: boolean; scheduler: boolean; reports: boolean };
const KEEP_MS = 20_000;
let kept: { at: number; health: Promise<Health> } | null = null;

async function check(): Promise<Health> {
  try {
    const { data, error } = await serverKeyClient()
      .rpc("service_health")
      .abortSignal(AbortSignal.timeout(8000));
    const d = data as { scheduler?: boolean; reports?: boolean } | null;
    const database = !error && Boolean(d);
    const scheduler = d?.scheduler === true;
    const reports = d?.reports === true;
    return { ok: database && scheduler && reports, database, scheduler, reports };
  } catch {
    return { ok: false, database: false, scheduler: false, reports: false };
  }
}

export async function GET() {
  if (!kept || Date.now() - kept.at > KEEP_MS) kept = { at: Date.now(), health: check() };
  const health = await kept.health;
  return Response.json(health, {
    status: health.ok ? 200 : 503,
    headers: { "Cache-Control": "no-store" },
  });
}
