import "server-only";
import { createHash } from "node:crypto";
import type { SupabaseClient } from "@supabase/supabase-js";
import { serverKeyClient } from "@/core/auth/supabase";
import { isRequestKey } from "./key";

export { isRequestKey } from "./key";

/**
 * A key of its own for each database save inside one user action (for example an address and
 * then a note), made from the action's one-time key: the same action again gives the same keys.
 */
export function partKey(requestKey: string, part: string): string {
  const h = createHash("sha256").update(`${requestKey}:${part}`).digest("hex");
  // Shaped as a UUID (version 8, "custom"), so the database's key rule accepts it.
  return `${h.slice(0, 8)}-${h.slice(8, 12)}-8${h.slice(13, 16)}-${(
    (parseInt(h.slice(16, 18), 16) & 0x3f) |
    0x80
  )
    .toString(16)
    .padStart(2, "0")}${h.slice(18, 20)}-${h.slice(20, 32)}`;
}

/**
 * One module door call with the person's one-time key (public.keyed_action, server only). The
 * same key again returns the first answer and saves nothing. A missing or malformed key is
 * refused by the database (request_key_invalid).
 */
export async function keyedDoor(
  door: string,
  sessionId: string,
  ip: string | null,
  action: string,
  args: Record<string, unknown>,
  requestKey: unknown,
): Promise<{
  data: unknown;
  error: { message: string; hint?: string | null; code?: string; details?: string | null } | null;
}> {
  const { data, error } = await serverKeyClient().rpc("keyed_action", {
    p_door: door,
    p_session_id: sessionId,
    p_ip: ip,
    p_action: action,
    p_args: args,
    p_request_key: isRequestKey(requestKey) ? requestKey : null,
  });
  return { data, error };
}

/** One listed table insert or update, as the signed-in person (public.keyed_write). */
export async function keyedWrite(
  db: Pick<SupabaseClient, "rpc">,
  table: string,
  op: "insert" | "update" | "update_all",
  id: string | null,
  row: Record<string, unknown>,
  requestKey: unknown,
) {
  return db.rpc("keyed_write", {
    p_table: table,
    p_op: op,
    p_id: id,
    p_row: row,
    p_request_key: isRequestKey(requestKey) ? requestKey : null,
  });
}

/** One listed function, as the signed-in person (public.keyed_rpc). */
export async function keyedRpc(
  db: Pick<SupabaseClient, "rpc">,
  fn: string,
  args: Record<string, unknown>,
  requestKey: unknown,
) {
  return db.rpc("keyed_rpc", {
    p_fn: fn,
    p_args: args,
    p_request_key: isRequestKey(requestKey) ? requestKey : null,
  });
}
