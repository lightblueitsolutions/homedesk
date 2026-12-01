import "server-only";
import type { SupabaseClient } from "@supabase/supabase-js";
import type { BookingSettings, JobAppointment } from "../model";

/** The settings page's data, or null for someone without "Manage settings". */
export async function loadBookingSettings(db: SupabaseClient): Promise<BookingSettings | null> {
  const { data, error } = await db.rpc("booking_settings");
  return error || !data ? null : (data as BookingSettings);
}

/** A job's slot panel data, or null when the person cannot see the job. */
export async function loadJobAppointment(
  db: SupabaseClient,
  jobId: string,
): Promise<JobAppointment | null> {
  const { data, error } = await db.rpc("job_appointment", { p_job_id: jobId });
  return error || !data ? null : (data as JobAppointment);
}

export interface AppointmentPlace {
  branch_id: string;
  branch_name: string;
  workspace_id: string;
  workspace_name: string;
}

/** Branch and workspace pairs with live slots that the person may see (calendar choices). */
export async function loadAppointmentPlaces(db: SupabaseClient): Promise<AppointmentPlace[]> {
  const { data, error } = await db.rpc("appointment_places");
  return error || !Array.isArray(data) ? [] : (data as AppointmentPlace[]);
}
