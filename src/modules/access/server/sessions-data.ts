import "server-only";
import { userClient } from "@/core/auth/supabase";
import { getRegionalSettings } from "@/core/regional/server";
import { formatDateTime } from "@/core/regional/formats";
import type { SessionRow } from "../ui/SessionList";

interface RawSession {
  session_id: string;
  staff_name: string | null;
  device: string | null;
  ip_address: string | null;
  place: string | null;
  signed_in_at: string;
  last_active_at: string;
  signed_in_by: string | null;
  is_assistant: boolean;
  is_current: boolean;
  owes_second_step?: boolean;
}

/**
 * Signed-in devices for the lists (standard 6.1 §5.5): "mine" for My profile, a staff id for one
 * person, or "company" for everyone. Read as the signed-in person: the database returns nothing
 * they may not see (only the Super Admin sees anyone else's); null when it could not be read. Times
 * in the company's format.
 */
export async function loadSessions(
  tenantId: string,
  which: "mine" | "company" | { staffId: string },
): Promise<SessionRow[] | null> {
  const db = await userClient();
  const { data, error } =
    which === "mine"
      ? await db.rpc("my_sessions")
      : await db.rpc("access_sessions", {
          p_staff_id: which === "company" ? null : which.staffId,
        });
  if (error || !Array.isArray(data)) return null;
  const rs = await getRegionalSettings(tenantId);
  const when = (iso: string) => (rs ? formatDateTime(new Date(iso), rs) : iso);
  return (data as RawSession[]).map((s) => ({
    sessionId: s.session_id,
    device: s.device ?? "-",
    place: s.place,
    ip: s.ip_address,
    signedIn: when(s.signed_in_at),
    lastActive: when(s.last_active_at),
    by: s.signed_in_by === "code" ? "code" : s.signed_in_by === "password" ? "password" : null,
    isCurrent: s.is_current,
    isAssistant: s.is_assistant,
    owes: s.owes_second_step === true,
    staffName: s.staff_name ?? undefined,
  }));
}
