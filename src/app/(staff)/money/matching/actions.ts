"use server";

import { headers } from "next/headers";
import { can, getAccess } from "@/core/auth/access";
import { visitorIp } from "@/core/auth/request";
import { currentSessionId } from "@/core/auth/sign-in";
import { keyedDoor } from "@/core/idempotency/server";
import { unpackLines } from "@/modules/matching/lib/lines";
import {
  isDayText,
  MATCHING_ERRORS,
  type MatchInput,
  type MatchingError,
  type MatchingResult,
} from "@/modules/matching/model";

// The one save of bill matching. The screen sends the lines it read; the database checks the right,
// the location and every line again, compares, and saves the result. It changes no order or bill.

const no = (error: MatchingError): { ok: false; error: MatchingError } => ({ ok: false, error });

export async function matchBills(
  input: MatchInput,
  requestKey: string,
): Promise<MatchingResult<{ id: string }>> {
  const me = await getAccess();
  if (!me || me.kind !== "staff") return no("not_signed_in");
  if (!can(me, "insights.reconciliation_upload")) return no("not_allowed");
  const sessionId = await currentSessionId();
  if (!sessionId) return no("not_signed_in");
  const lines = unpackLines(input?.lines);
  if (!lines) return no("value_invalid");
  if (!isDayText(input.from) || !isDayText(input.to)) return no("dates_invalid");

  const { data, error } = await keyedDoor(
    "reconciliation_action",
    sessionId,
    visitorIp(await headers()),
    "compare",
    {
      branch_id: input.branchId,
      from: input.from,
      to: input.to,
      file_name: String(input.fileName ?? "")
        .replace(/\p{Cc}+/gu, " ")
        .slice(-200),
      column_map: input.columns,
      rows: lines,
    },
    requestKey,
  );
  if (error) {
    const known = MATCHING_ERRORS.find((k) => k === error.hint);
    return no(known ?? (error.code === "42501" ? "not_allowed" : "failed"));
  }
  return { ok: true, data: { id: (data as { id: string }).id } };
}
