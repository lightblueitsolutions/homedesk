import "server-only";
import type { SupabaseClient } from "@supabase/supabase-js";
import { addressPoint, type JobLocation, type LocateSettings, type LocationChange } from "../model";

// Reads for the staff screens. Each runs as the signed-in person: row level security and the
// database's own visibility checks decide what comes back.

type Raw = {
  job_id: string;
  has_address: boolean;
  latitude: number | string | null;
  longitude: number | string | null;
  source: string | null;
  can_change: boolean;
  is_feature_on: boolean;
  country_code: string;
  mobile: string | null;
  link_missing?: boolean;
  open_link: { request_id: string; expires_at: string; use_count: number; max_uses: number } | null;
  history: {
    id: string;
    source: LocationChange["source"];
    latitude: number | string | null;
    longitude: number | string | null;
    at: string;
    by: string | null;
  }[];
};

export async function loadJobLocation(
  db: SupabaseClient,
  jobId: string,
): Promise<JobLocation | null> {
  const { data, error } = await db.rpc("locate_job", { p_job_id: jobId });
  if (error || !data) return null;
  const r = data as Raw;
  return {
    jobId: r.job_id,
    hasAddress: r.has_address,
    point: addressPoint(r.latitude, r.longitude),
    source: r.source,
    canChange: r.can_change,
    isFeatureOn: r.is_feature_on,
    countryCode: r.country_code,
    mobile: r.mobile,
    linkMissing: r.link_missing === true,
    openLink: r.open_link
      ? {
          requestId: r.open_link.request_id,
          expiresAt: r.open_link.expires_at,
          useCount: r.open_link.use_count,
          maxUses: r.open_link.max_uses,
        }
      : null,
    history: (r.history ?? []).map((h) => ({
      id: h.id,
      source: h.source,
      point: addressPoint(h.latitude, h.longitude),
      at: h.at,
      by: h.by,
    })),
  };
}

/** The point a link made during a first entry has received so far (only its maker reads it). */
export async function loadRequestPoint(
  db: SupabaseClient,
  requestId: string,
): Promise<{
  point: ReturnType<typeof addressPoint>;
  accuracy: number | null;
  ended: boolean;
} | null> {
  const { data, error } = await db
    .from("location_requests")
    .select("captured_latitude, captured_longitude, captured_accuracy_m, expires_at, revoked_at")
    .eq("id", requestId)
    .maybeSingle();
  if (error || !data) return null;
  return {
    point: addressPoint(data.captured_latitude, data.captured_longitude),
    accuracy: data.captured_accuracy_m ?? null,
    ended: Boolean(data.revoked_at) || new Date(data.expires_at).getTime() <= Date.now(),
  };
}

export async function loadLocateSettings(
  db: SupabaseClient,
  tenantId: string,
): Promise<LocateSettings | null> {
  const { data, error } = await db
    .from("tenant_settings")
    .select("is_location_link_on, location_link_hours, location_link_uses")
    .eq("tenant_id", tenantId)
    .maybeSingle();
  if (error || !data) return null;
  return {
    on: Boolean(data.is_location_link_on),
    hours: Number(data.location_link_hours),
    uses: Number(data.location_link_uses),
  };
}

/** Is the feature on for this company (first entry shows the link buttons only then)? */
export async function isLocateOn(db: SupabaseClient, tenantId: string): Promise<boolean> {
  return (await loadLocateSettings(db, tenantId))?.on ?? false;
}
