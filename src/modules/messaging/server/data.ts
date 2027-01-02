import "server-only";
import type { SupabaseClient } from "@supabase/supabase-js";

// Reads for the messaging screens. Every one runs as the signed-in person (the caller passes the
// user's database connection), so row level security decides what comes back.

export interface PanelTemplate {
  id: string;
  name: string;
  when_used: string;
}
export interface PanelLogRow {
  kind: "template" | "rating_link" | "google_review" | "tracking_link";
  template_name: string | null;
  when_used: string | null;
  by: string;
  at: string;
}
export interface MessagesPanelData {
  can_message: boolean;
  has_mobile: boolean;
  is_completed: boolean;
  is_cancelled: boolean;
  ratings_on: boolean;
  templates: PanelTemplate[];
  log: PanelLogRow[];
  rating_link: {
    sent_at: string;
    expires_at: string;
    state: "open" | "used" | "expired" | "replaced";
  } | null;
  is_rated: boolean;
  rating: {
    product: number | null;
    driver: number | null;
    service: number | null;
    lowest: number;
    comment: string | null;
    at: string;
  } | null;
  google_prompt: boolean;
  has_review_link: boolean;
  tracking_link_live: boolean;
}

export async function loadPanel(
  db: SupabaseClient,
  jobId: string,
): Promise<MessagesPanelData | null> {
  const { data, error } = await db.rpc("messaging_job_panel", { p_job_id: jobId });
  if (error || !data) return null;
  return data as MessagesPanelData;
}

export interface RatingRow {
  id: string;
  created_at: string;
  job_id: string;
  job_number: string;
  branch_name: string;
  product_stars: number | null;
  driver_stars: number | null;
  service_stars: number | null;
  lowest_stars: number;
  comment: string | null;
}

type Row = Record<string, unknown>;

/** The newest 200 ratings the person may see (the database applies the visibility setting). */
export async function loadRatings(db: SupabaseClient): Promise<RatingRow[]> {
  const { data } = await db
    .from("ratings")
    .select(
      "id, created_at, job_id, product_stars, driver_stars, service_stars, lowest_stars, comment, jobs(job_number), branches(name)",
    )
    .order("created_at", { ascending: false })
    .limit(200);
  return ((data ?? []) as Row[]).map((r) => ({
    id: r.id as string,
    created_at: r.created_at as string,
    job_id: r.job_id as string,
    job_number: ((r.jobs as Row | null)?.job_number as string) ?? "",
    branch_name: ((r.branches as Row | null)?.name as string) ?? "",
    product_stars: (r.product_stars as number | null) ?? null,
    driver_stars: (r.driver_stars as number | null) ?? null,
    service_stars: (r.service_stars as number | null) ?? null,
    lowest_stars: r.lowest_stars as number,
    comment: (r.comment as string | null) ?? null,
  }));
}

export interface RatingSettings {
  isRatingRequestSent: boolean;
  ratingVisibility: "by_role" | "by_named_users";
  googleReviewPromptAfter: "five_stars" | "any_rating";
  staff: { id: string; name: string; isViewer: boolean }[];
  branches: { id: string; name: string; googleReviewLink: string | null }[];
}

export async function loadRatingSettings(
  db: SupabaseClient,
  tenantId: string,
  /** The person's own locations: the row rules may also name others, for orders (DL-5923). */
  branchIds: readonly string[],
): Promise<RatingSettings> {
  const [s, staff, viewers, branches] = await Promise.all([
    db
      .from("tenant_settings")
      .select("is_rating_request_sent, rating_visibility, google_review_prompt_after")
      .eq("tenant_id", tenantId)
      .maybeSingle(),
    db
      .from("staff_profiles")
      .select("id, full_name, status")
      .eq("status", "active")
      .order("full_name"),
    db.from("rating_viewers").select("staff_id, is_enabled"),
    db.from("branches").select("id, name, google_review_link, is_active").order("name"),
  ]);
  // Never the standard rules or an empty list in place of the company's own: the page would offer to save them.
  for (const r of [s, staff, viewers, branches]) if (r.error) throw r.error;
  const st = (s.data ?? {}) as Row;
  const on = new Set(
    ((viewers.data ?? []) as Row[]).filter((v) => v.is_enabled).map((v) => v.staff_id as string),
  );
  return {
    isRatingRequestSent: st.is_rating_request_sent !== false,
    ratingVisibility: st.rating_visibility === "by_named_users" ? "by_named_users" : "by_role",
    googleReviewPromptAfter:
      st.google_review_prompt_after === "any_rating" ? "any_rating" : "five_stars",
    staff: ((staff.data ?? []) as Row[]).map((r) => ({
      id: r.id as string,
      name: r.full_name as string,
      isViewer: on.has(r.id as string),
    })),
    branches: ((branches.data ?? []) as Row[])
      .filter((r) => branchIds.includes(r.id as string))
      .map((r) => ({
        id: r.id as string,
        name: r.name as string,
        googleReviewLink: (r.google_review_link as string | null) ?? null,
      })),
  };
}

/** A workspace's pending lead sound settings (DL-175). */
export interface LeadSoundWorkspace {
  id: string;
  name: string;
  isPendingLeadsOn: boolean;
  isSoundOn: boolean;
  sound: string;
  volume: number;
  isRepeatOn: boolean;
  repeatMinutes: number;
}

export async function loadLeadSoundSettings(db: SupabaseClient): Promise<LeadSoundWorkspace[]> {
  const { data } = await db
    .from("workspaces")
    .select(
      "id, display_name, is_pending_leads_on, is_pending_sound_on, pending_sound, pending_sound_volume, is_pending_reminder_on, pending_reminder_minutes, is_active, sort_order",
    )
    .eq("is_active", true)
    .order("sort_order");
  return ((data ?? []) as Record<string, unknown>[]).map((r) => ({
    id: String(r.id),
    name: String(r.display_name),
    isPendingLeadsOn: Boolean(r.is_pending_leads_on),
    isSoundOn: Boolean(r.is_pending_sound_on),
    sound: String(r.pending_sound),
    volume: Number(r.pending_sound_volume),
    isRepeatOn: Boolean(r.is_pending_reminder_on),
    repeatMinutes: Number(r.pending_reminder_minutes),
  }));
}

/**
 * Adds each pending lead notice's sound: the sound of the lead's workspace, or null when that
 * workspace has its sound off (DL-175). Read as the person, so only jobs they may see count.
 */
export async function withLeadSounds<
  T extends { event_key: string; record_id?: string | null; read_at: string | null },
>(
  db: SupabaseClient,
  items: T[],
  alertEvents: Set<string>,
): Promise<(T & { sound?: { key: string; volume: number } | null })[]> {
  const jobIds = [
    ...new Set(
      items
        .filter((i) => !i.read_at && alertEvents.has(i.event_key) && i.record_id)
        .map((i) => i.record_id as string),
    ),
  ];
  if (!jobIds.length) return items;
  const { data: jobs } = await db.from("jobs").select("id, workspace_id").in("id", jobIds);
  const wsIds = [
    ...new Set(((jobs ?? []) as { workspace_id: string }[]).map((j) => j.workspace_id)),
  ];
  const { data: spaces } = wsIds.length
    ? await db
        .from("workspaces")
        .select("id, is_pending_sound_on, pending_sound, pending_sound_volume")
        .in("id", wsIds)
    : { data: [] };
  const byWs = new Map(
    ((spaces ?? []) as Record<string, unknown>[]).map((w) => [
      String(w.id),
      w.is_pending_sound_on
        ? { key: String(w.pending_sound), volume: Number(w.pending_sound_volume) }
        : null,
    ]),
  );
  const byJob = new Map(
    ((jobs ?? []) as { id: string; workspace_id: string }[]).map((j) => [
      j.id,
      byWs.get(j.workspace_id) ?? null,
    ]),
  );
  return items.map((i) =>
    i.record_id && byJob.has(i.record_id) ? { ...i, sound: byJob.get(i.record_id) ?? null } : i,
  );
}
