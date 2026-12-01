import { randomBytes } from "node:crypto";
import { getAccess, isSuperAdmin } from "@/core/auth/access";
import { siteOrigin } from "@/core/auth/request";
import { isUuid, reply, readRequest, str } from "@/core/auth/route";
import { currentSessionId } from "@/core/auth/sign-in";
import { serverKeyClient } from "@/core/auth/supabase";
import { PLATFORM_ROLES, newUserProblems, type PlatformRoleKey } from "@/modules/platform/model";

const ACTIONS = new Set(["add", "set_role", "deactivate", "reactivate", "new_link"]);

/**
 * Super admin: platform users (Phase 4 section 3.2). Checked here (Super admin only; Support is
 * view only), then the database acts as the caller's live session with the verified visitor
 * address and checks the Super admin again, with every rule (not oneself, never the last Super
 * admin, usernames unique across HomeDesk).
 *
 * "add": a new person gets a Supabase Auth user for a random hidden address with a random password
 * nobody knows (HomeDesk checks passwords itself, DL-030); they choose their own password from a
 * one-time set-up link (24 hours, once) and always sign in with password plus an email code.
 */
export async function POST(request: Request, ctx: { params: Promise<{ action: string }> }) {
  const { action } = await ctx.params;
  if (!ACTIONS.has(action)) return reply({ error: "not_found" }, 404);
  const r = await readRequest(request);
  if (!r.ok) return r.response;
  const access = await getAccess();
  if (!access) return reply({ error: "not_signed_in" }, 401);
  if (!isSuperAdmin(access)) return reply({ error: "not_allowed" }, 403);
  const sessionId = await currentSessionId();
  if (!sessionId) return reply({ error: "not_signed_in" }, 401);

  const admin = serverKeyClient();
  const b = r.body;
  let target: string | null = null;
  let values: Record<string, unknown> = {};
  let madeUser: string | null = null;

  if (action === "add") {
    const input = {
      fullName: str(b.full_name, 200) ?? "",
      username: (str(b.username, 60) ?? "").trim().toLowerCase(),
      email: (str(b.email, 300) ?? "").trim(),
      role: (str(b.role, 20) ?? "") as PlatformRoleKey,
    };
    const problems = newUserProblems(input);
    if (problems.length) return reply({ error: problems[0] }, 400);
    const loginEmail = `p.${randomBytes(16).toString("hex")}@login.homedesk.invalid`;
    const { data: created, error: createError } = await admin.auth.admin.createUser({
      email: loginEmail,
      password: randomBytes(32).toString("base64url"),
      email_confirm: true,
    });
    if (createError || !created?.user) return reply({ error: "unavailable" }, 503);
    madeUser = created.user.id;
    target = madeUser;
    values = {
      full_name: input.fullName.trim(),
      username: input.username,
      email: input.email,
      role: input.role,
    };
  } else {
    target = isUuid(b.user_id) ? b.user_id : null;
    if (!target) return reply({ error: "invalid" }, 400);
    if (action === "set_role") {
      const role = str(b.role, 20);
      if (!role || !(PLATFORM_ROLES as readonly string[]).includes(role))
        return reply({ error: "role" }, 400);
      values = { role };
    }
  }

  const { data, error } = await admin.rpc("platform_user_action", {
    p_session_id: sessionId,
    p_ip: r.visitor.ip,
    p_action: action,
    p_target: target,
    p_values: values,
  });
  const outcome = (data as { outcome?: string; token?: string } | null) ?? null;
  if (error || !outcome || outcome.outcome !== "ok") {
    // A sign-in made for a person the database refused is removed again, so nothing is left over.
    if (madeUser) await admin.auth.admin.deleteUser(madeUser).catch(() => undefined);
    if (error) return reply({ error: error.code === "42501" ? "not_allowed" : "unavailable" }, 400);
    return reply({ error: outcome?.outcome ?? "invalid" }, 400);
  }
  if (outcome.token) {
    return reply({ ok: true, link: `${siteOrigin(request)}/link/${outcome.token}` });
  }
  return reply({ ok: true });
}
