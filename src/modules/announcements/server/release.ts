import "server-only";
import { serverKeyClient } from "@/core/auth/supabase";

/**
 * Sends the bell notices of announcements whose start time has come (a scheduled announcement has
 * none until then). Called from the bell's refresh, so people get it within seconds of the start.
 * Safe to call at any time and by anyone's screen: the database releases each announcement once.
 */
export async function releaseDueAnnouncements(tenantId: string): Promise<void> {
  try {
    await serverKeyClient().rpc("announcements_release_due", { p_tenant_id: tenantId });
  } catch {
    // The next refresh tries again.
  }
}
