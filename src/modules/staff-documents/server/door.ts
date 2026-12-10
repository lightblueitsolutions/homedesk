import "server-only";
import { headers } from "next/headers";
import { getAccess } from "@/core/auth/access";
import { visitorIp } from "@/core/auth/request";
import { currentSessionId } from "@/core/auth/sign-in";
import { staffDocErrorKeys, type StaffDocResult } from "../model";
import { keyedDoor } from "@/core/idempotency/server";

export type StaffDocAction = "add" | "update" | "remove" | "open" | "type_save";

/**
 * One change through the server-only door (staff_documents_action): it acts as the person's live
 * session and records the visitor address verified from the hosting platform's own headers. The
 * database checks who may do it and every rule again; its refusals come back as language keys.
 */
export async function door<T>(
  action: StaffDocAction,
  args: Record<string, unknown>,
  requestKey?: unknown,
): Promise<StaffDocResult<T>> {
  const me = await getAccess();
  if (!me || me.kind !== "staff") return { ok: false, errors: ["not_signed_in"] };
  const sessionId = await currentSessionId();
  if (!sessionId) return { ok: false, errors: ["not_signed_in"] };
  const { data, error } = await keyedDoor(
    "staff_documents_action",
    sessionId,
    visitorIp(await headers()),
    action,
    args,
    requestKey ?? (args as { request_key?: unknown }).request_key,
  );
  if (error) return { ok: false, errors: staffDocErrorKeys(error) };
  return { ok: true, data: (data as { data: T }).data };
}
