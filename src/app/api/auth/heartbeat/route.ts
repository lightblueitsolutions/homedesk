import { reply, readRequest } from "@/core/auth/route";
import { userClient } from "@/core/auth/supabase";

// The screen calls this when the person has done something (at most once a minute), so the
// session's idle clock restarts. Background refreshes never call it.
export async function POST(request: Request) {
  const r = await readRequest(request);
  if (!r.ok) return r.response;
  const supabase = await userClient();
  const { data, error } = await supabase.rpc("my_session_touch");
  if (error || !data) return reply({ status: "unknown" }, 401);
  const s = data as { status: string; idle_minutes: number };
  return reply({ status: s.status, idleMinutes: s.idle_minutes }, s.status === "live" ? 200 : 401);
}
