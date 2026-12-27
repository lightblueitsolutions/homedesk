import "server-only";
import type { SupabaseClient } from "@supabase/supabase-js";
import {
  argsFrom,
  type Asked,
  type Leaderboard,
  type OrdersBehind,
  type Scorecard,
  type ScorecardSettings,
  type Team,
} from "../model";

// Reads for the scorecards. All run as the signed-in person: the database decides whose card,
// which numbers and which orders they see, and answers nothing for the rest.

/** Null: nothing there for this reader. "failed": the read itself went wrong, and the page says so. */
async function read<T>(
  db: SupabaseClient,
  name: string,
  asked: Asked,
): Promise<T | null | "failed"> {
  const { data, error } = await db.rpc(name, { p: argsFrom(asked) });
  return error ? "failed" : ((data as T | null) ?? null);
}

export const loadScorecard = (db: SupabaseClient, a: Asked) => read<Scorecard>(db, "scorecard", a);
export const loadTeam = (db: SupabaseClient, a: Asked) => read<Team>(db, "scorecard_team", a);
export const loadOrdersBehind = (db: SupabaseClient, a: Asked) =>
  read<OrdersBehind>(db, "scorecard_orders", a);
export const loadLeaderboard = (db: SupabaseClient, a: Asked) =>
  read<Leaderboard>(db, "leaderboard", a);

export async function loadScorecardSettings(
  db: SupabaseClient,
  tenantId: string,
): Promise<ScorecardSettings | null> {
  const { data, error } = await db
    .from("scorecard_settings")
    .select("driver_delivery_weight_percent, is_public_leaderboard")
    .eq("tenant_id", tenantId)
    .maybeSingle();
  if (error || !data) return null;
  return {
    deliveryWeight: Number(data.driver_delivery_weight_percent),
    leaderboard: data.is_public_leaderboard === true,
  };
}
