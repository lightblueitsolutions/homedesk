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
    branches: ((branches.data ?? []) as Row[]).map((r) => ({
      id: r.id as string,
      name: r.name as string,
      googleReviewLink: (r.google_review_link as string | null) ?? null,
    })),
  };
}
