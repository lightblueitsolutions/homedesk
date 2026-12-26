"use server";

import { randomBytes } from "node:crypto";
import { getAccess } from "@/core/auth/access";
import { isUuid } from "@/core/auth/route";
import { userClient } from "@/core/auth/supabase";
import {
  LOGO_BUCKET,
  LOGO_MAX_BYTES,
  logoMime,
  logoProblem,
  newLogoPath,
  type LogoProblem,
  type LogoTarget,
} from "./model";

// Square logos (standard 6.1 §2.3, §3.3; DL-3371). The server reads the picture and refuses one
// that is not square; storage then accepts the file only from someone who may change that logo
// (as the signed-in person, never the service key), and the database's door checks again.

export type LogoResult =
  { ok: true } | { ok: false; error: LogoProblem | "not_allowed" | "failed" };

function target(
  v: unknown,
  branch: unknown,
): { target: LogoTarget; branchId: string | null } | null {
  if (v === "company") return { target: "company", branchId: null };
  if (v === "location" && typeof branch === "string" && isUuid(branch))
    return { target: "location", branchId: branch };
  return null;
}

export async function uploadLogo(form: FormData): Promise<LogoResult> {
  const me = await getAccess();
  if (!me || me.kind !== "staff" || !me.tenantId) return { ok: false, error: "not_allowed" };
  const which = target(form.get("target"), form.get("branchId"));
  const file = form.get("file");
  if (!which || !(file instanceof File)) return { ok: false, error: "failed" };
  if (file.size > LOGO_MAX_BYTES) return { ok: false, error: "logo_size" };
  const bytes = new Uint8Array(await file.arrayBuffer());
  const check = logoProblem(bytes);
  if (check.problem) return { ok: false, error: check.problem };
  const path = newLogoPath(
    me.tenantId,
    which.target,
    which.branchId,
    check.type,
    randomBytes(12).toString("base64url"),
  );
  const db = await userClient();
  const up = await db.storage
    .from(LOGO_BUCKET)
    .upload(path, bytes, { contentType: logoMime(check.type), upsert: false });
  if (up.error) return { ok: false, error: "not_allowed" };
  return point(which.target, which.branchId, path);
}

export async function removeLogo(targetName: string, branchId: string | null): Promise<LogoResult> {
  const me = await getAccess();
  if (!me || me.kind !== "staff") return { ok: false, error: "not_allowed" };
  const which = target(targetName, branchId);
  if (!which) return { ok: false, error: "failed" };
  return point(which.target, which.branchId, null);
}

async function point(
  t: LogoTarget,
  branchId: string | null,
  path: string | null,
): Promise<LogoResult> {
  const db = await userClient();
  const { data, error } = await db.rpc("save_logo", {
    p_target: t,
    p_branch_id: branchId,
    p_path: path,
  });
  if (error) return { ok: false, error: "failed" };
  if (data === "ok") return { ok: true };
  return { ok: false, error: data === "not_allowed" ? "not_allowed" : "failed" };
}
