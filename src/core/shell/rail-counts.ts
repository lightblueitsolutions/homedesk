import type { SupabaseClient } from "@supabase/supabase-js";
import type { RailCounts } from "./AppShell";

/**
 * The small numbers on the left menu: pending leads waiting on the workspace home (red), my open
 * leads, and open complaints. Read as the signed-in person, so row rules decide what they count.
 * A count that cannot be read is simply left off; the menu never fails because of one.
 */
export async function loadRailCounts(db: SupabaseClient, staffId: string): Promise<RailCounts> {
  const head = { count: "exact" as const, head: true };
  const [pending, leads, complaints] = await Promise.allSettled([
    db
      .from("jobs")
      .select("id", head)
      .eq("is_pending_lead", true)
      .is("completed_at", null)
      .is("cancelled_at", null),
    db
      .from("leads")
      .select("id", head)
      .eq("owner_staff_id", staffId)
      .in("status", ["new", "follow_up"]),
    db.from("complaints").select("id", head).in("status", ["open", "in_progress", "reopened"]),
  ]);
  const n = (r: PromiseSettledResult<{ count: number | null; error: unknown }>) =>
    r.status === "fulfilled" && !r.value.error ? (r.value.count ?? 0) : 0;
  const out: RailCounts = {};
  const p = n(pending);
  if (p > 0) out["jobs-home"] = { count: p, alert: true };
  const l = n(leads);
  if (l > 0) out["leads-mine"] = { count: l };
  const c = n(complaints);
  if (c > 0) out["complaints-list"] = { count: c, alert: true };
  return out;
}
