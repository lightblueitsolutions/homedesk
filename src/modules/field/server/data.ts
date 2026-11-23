import "server-only";
import type { SupabaseClient } from "@supabase/supabase-js";
import type { DispatchOptions, FieldHomeData, FieldJobData } from "../model";

// Reads for the field screens. Each runs as the signed-in person; the database functions check
// that the person is on the job's team (or may dispatch it) and return only what the screen needs.

export async function loadFieldHome(db: SupabaseClient): Promise<FieldHomeData | null> {
  const { data, error } = await db.rpc("field_home");
  if (error || !data) return null;
  return data as FieldHomeData;
}

export async function loadFieldJob(
  db: SupabaseClient,
  jobId: string,
): Promise<FieldJobData | null> {
  const { data, error } = await db.rpc("field_job", { p_job_id: jobId });
  if (error || !data) return null;
  return data as FieldJobData;
}

export async function loadDispatchOptions(
  db: SupabaseClient,
  jobId: string,
): Promise<DispatchOptions | null> {
  const { data, error } = await db.rpc("field_dispatch_options", { p_job_id: jobId });
  if (error || !data) return null;
  return data as DispatchOptions;
}

export interface FieldSettings {
  timeZone: string;
  countryCode: string;
}

export async function loadFieldSettings(
  db: SupabaseClient,
  tenantId: string,
): Promise<FieldSettings> {
  const { data } = await db
    .from("tenant_settings")
    .select("time_zone, phone_country_code")
    .eq("tenant_id", tenantId)
    .maybeSingle();
  const s = (data ?? {}) as Record<string, unknown>;
  return {
    timeZone: (s.time_zone as string) ?? "Asia/Kolkata",
    countryCode: (s.phone_country_code as string) ?? "+91",
  };
}

/** 10-minute links to the job's photos, signed as the person (storage rules check the tenant). */
export async function signFiles(
  db: SupabaseClient,
  tenantId: string,
  paths: string[],
): Promise<Record<string, string>> {
  const safe = paths.filter((p) => p.startsWith(`${tenantId}/customers/`) && !p.includes(".."));
  if (!safe.length) return {};
  const { data } = await db.storage.from("attachments").createSignedUrls(safe, 600);
  const out: Record<string, string> = {};
  for (const row of data ?? []) if (row.path && row.signedUrl) out[row.path] = row.signedUrl;
  return out;
}

/** The two location-history switches: the company's and this person's own agreement (DL-086). */
export async function loadHistorySwitches(
  db: SupabaseClient,
  tenantId: string,
  staffId: string,
): Promise<{ companyKeeps: boolean; myConsent: boolean }> {
  const [company, mine] = await Promise.all([
    db
      .from("tenant_settings")
      .select("is_location_history_kept")
      .eq("tenant_id", tenantId)
      .maybeSingle(),
    db
      .from("staff_profiles")
      .select("has_location_history_consent")
      .eq("id", staffId)
      .maybeSingle(),
  ]);
  return {
    companyKeeps: Boolean(
      (company.data as Record<string, unknown> | null)?.is_location_history_kept,
    ),
    myConsent: Boolean((mine.data as Record<string, unknown> | null)?.has_location_history_consent),
  };
}
