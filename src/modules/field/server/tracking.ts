import "server-only";
import { linkAnswer } from "@/core/auth/link-read";
import { serverKeyClient } from "@/core/auth/supabase";
import { isTrackingCode, type TrackingData } from "../model";

/**
 * The public tracking page's data (Phase 1 section 8.3; Playbook 10.1 item 6). Nobody is signed
 * in: the server looks the code up through one server-only database function that checks the
 * code's fingerprint, the job's state and the visitor's miss count, and returns only the fields
 * the page may show. The page never queries a table itself.
 */
export async function loadTracking(
  code: string,
  ip: string | null,
  countMap: boolean,
): Promise<TrackingData> {
  if (!isTrackingCode(code)) return { state: "not_found" };
  const answer = await serverKeyClient().rpc("tracking_page", {
    p_token: code,
    p_ip: ip,
    p_count_map: countMap,
  });
  return linkAnswer<TrackingData>("tracking_page", answer);
}
