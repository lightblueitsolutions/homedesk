"use server";

import { headers } from "next/headers";
import { getAccess } from "@/core/auth/access";
import { visitorIp } from "@/core/auth/request";
import { currentSessionId } from "@/core/auth/sign-in";
import { userClient } from "@/core/auth/supabase";
import {
  ROLE_KEYS,
  errorKeysFrom,
  isDay,
  isUuid,
  type ActionResult,
  type Dashboard,
  type DashboardAccess,
  type RoleKey,
} from "@/modules/insights/model";
import { loadDashboard, loadDashboardAccess } from "@/modules/insights/server/data";
import { keyedDoor } from "@/core/idempotency/server";

// Server actions for the dashboard (DL-350 to DL-359). Reads run as the signed-in person and the
// database decides what they may see. The two access changes are the Owner's only; each is checked
// here first, then goes through ONE server-only database call (dashboard_action) that acts as the
// person's live session, checks again that they are the Owner, and records the visitor address
// verified from the hosting platform's own headers (PR 5's one-call pattern).

const asRecord = (v: unknown): Record<string, unknown> | null =>
  v && typeof v === "object" && !Array.isArray(v) ? (v as Record<string, unknown>) : null;

/** The dashboard again, for the live refresh and the pickers of days, location and workspace. A read only. */
export async function refreshDashboard(input: unknown): Promise<Dashboard | null> {
  const me = await getAccess();
  if (!me || me.kind !== "staff") return null;
  const r = asRecord(input);
  if (!r) return null;
  const q = { from: null, to: null, branchId: null, workspaceId: null, ...r };
  for (const d of [q.from, q.to]) if (d !== null && !isDay(d)) return null;
  for (const id of [q.branchId, q.workspaceId]) if (id !== null && !isUuid(id)) return null;
  return loadDashboard(await userClient(), {
    from: q.from,
    to: q.to,
    branchId: q.branchId,
    workspaceId: q.workspaceId,
  });
}

/** The roles and their dashboard keys, for the Owner. */
export async function reloadDashboardAccess(): Promise<DashboardAccess | null> {
  const me = await getAccess();
  if (!me || me.kind !== "staff" || !me.isOwner) return null;
  return loadDashboardAccess(await userClient());
}

async function door<T>(
  action: string,
  args: Record<string, unknown>,
  requestKey?: unknown,
): Promise<ActionResult<T>> {
  const me = await getAccess();
  if (!me || me.kind !== "staff") return { ok: false, errors: ["not_signed_in"] };
  if (!me.isOwner) return { ok: false, errors: ["not_allowed"] };
  const sessionId = await currentSessionId();
  if (!sessionId) return { ok: false, errors: ["not_signed_in"] };
  const { data, error } = await keyedDoor(
    "dashboard_action",
    sessionId,
    visitorIp(await headers()),
    action,
    args,
    requestKey ?? (args as { request_key?: unknown }).request_key,
  );
  if (error) return { ok: false, errors: errorKeysFrom(error) };
  return { ok: true, data: (data as { data: T }).data };
}

/** Switch one dashboard key of a custom role on or off. */
export async function setRoleKey(
  input: unknown,
  requestKey: string,
): Promise<ActionResult<{ role_id: string; key: RoleKey; on: boolean }>> {
  const r = asRecord(input);
  if (
    !r ||
    !isUuid(r.roleId) ||
    typeof r.on !== "boolean" ||
    !(ROLE_KEYS as readonly unknown[]).includes(r.key)
  ) {
    return { ok: false, errors: ["value_invalid"] };
  }
  return door("set_role_key", { role_id: r.roleId, key: r.key, on: r.on }, requestKey);
}

/** Create a view-only dashboard role. */
export async function createViewerRole(
  input: unknown,
  requestKey: string,
): Promise<ActionResult<{ role_id: string; name: string }>> {
  const r = asRecord(input);
  if (
    !r ||
    typeof r.name !== "string" ||
    r.name.length > 200 ||
    typeof r.compare !== "boolean" ||
    typeof r.allBranches !== "boolean"
  ) {
    return { ok: false, errors: ["value_invalid"] };
  }
  const name = r.name.trim();
  if (name.length < 2 || name.length > 60) return { ok: false, errors: ["name_invalid"] };
  return door(
    "create_viewer_role",
    { name, compare: r.compare, all_branches: r.allBranches },
    requestKey,
  );
}
