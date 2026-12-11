import { can, getAccess } from "@/core/auth/access";
import { isUuid, reply, readRequest, str } from "@/core/auth/route";
import { userClient } from "@/core/auth/supabase";
import { usernameChecks } from "@/core/auth/throttle";

/**
 * The staff form's live "is this username free?" check (standard 5.1, DL-2861). Only while adding a
 * person or changing a username; only for people who may manage staff; 60 checks a minute per
 * internet address. The database checks the permission again and answers available, taken or
 * invalid: never who holds a name.
 */
export async function POST(request: Request) {
  const r = await readRequest(request);
  if (!r.ok) return r.response;
  const access = await getAccess();
  if (!access || access.kind !== "staff") return reply({ error: "signed_out" }, 401);
  if (!access.isOwner && !can(access, "access.manage_staff"))
    return reply({ error: "forbidden" }, 403);
  if (!usernameChecks.allow(r.visitor.ip)) return reply({ error: "slow_down" }, 429);
  const username = str(r.body.username, 40);
  const staffId =
    r.body.staffId == null ? null : isUuid(r.body.staffId) ? r.body.staffId : undefined;
  if (username === null || staffId === undefined) return reply({ error: "bad_request" }, 400);
  const db = await userClient();
  const { data, error } = await db.rpc("access_username_check", {
    p_username: username,
    p_staff_id: staffId,
  });
  if (error) {
    if (error.code === "42501") return reply({ error: "forbidden" }, 403);
    return reply({ error: "unavailable" }, 503);
  }
  const result = data === "available" || data === "taken" ? data : "invalid";
  return reply({ result });
}
