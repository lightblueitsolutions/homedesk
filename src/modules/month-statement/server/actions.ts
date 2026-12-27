"use server";

import { headers } from "next/headers";
import { getAccess } from "@/core/auth/access";
import { visitorIp } from "@/core/auth/request";
import { currentSessionId } from "@/core/auth/sign-in";
import { keyedDoor } from "@/core/idempotency/server";
import { STATEMENT_ERRORS, type SaveAnswer, type StatementError } from "../model";

const no = (error: StatementError): SaveAnswer => ({ ok: false, error });

/** The Owner shows or hides "what is left". The database checks the Owner again. */
export async function saveLeftShown(
  input: { isShown: boolean },
  requestKey: string,
): Promise<SaveAnswer> {
  const me = await getAccess();
  if (!me || me.kind !== "staff") return no("not_signed_in");
  if (!me.isOwner) return no("not_allowed");
  const sessionId = await currentSessionId();
  if (!sessionId) return no("not_signed_in");
  if (typeof input?.isShown !== "boolean") return no("value_invalid");
  const { error } = await keyedDoor(
    "month_statement_action",
    sessionId,
    visitorIp(await headers()),
    "save_left",
    { is_shown: input.isShown },
    requestKey,
  );
  if (!error) return { ok: true };
  const known = STATEMENT_ERRORS.find((x) => x === error.hint);
  return no(known ?? (error.code === "42501" ? "not_allowed" : "failed"));
}
