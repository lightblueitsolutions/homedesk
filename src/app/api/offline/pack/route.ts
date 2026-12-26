import { getAccess } from "@/core/auth/access";
import { reply } from "@/core/auth/route";
import { userClient } from "@/core/auth/supabase";
import { getRegionalSettings } from "@/core/regional/server";

// The jobs a field person keeps on their phone for offline use (Phase 3 section 15). Read as the
// signed-in person: the database gives only their own open jobs, by the field job view's rules,
// and nothing at all while the company switch is off.
export async function GET() {
  const access = await getAccess();
  if (!access || access.kind !== "staff") return reply({ error: "not_signed_in" }, 401);
  const { data, error } = await (await userClient()).rpc("field_offline_pack");
  if (error || !data) return reply({ error: "failed" }, 503);
  // The phone has no company settings of its own while offline, so they travel with the jobs.
  const settings = await getRegionalSettings(access.tenantId);
  return reply({
    ...(data as Record<string, unknown>),
    ...(settings ? { formats: settings } : {}),
  });
}
