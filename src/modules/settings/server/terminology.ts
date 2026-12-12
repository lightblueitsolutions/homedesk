"use server";

import { getAccess } from "@/core/auth/access";
import { userClient } from "@/core/auth/supabase";
import { keyedRpc } from "@/core/idempotency/server";
import { TERM_KEYS, type TermWords } from "../terminology";

export type TerminologyResult = { ok: true } | { ok: false; error: string };

/** Database refusal hints the screen has words for; anything else is "could not save". */
const KNOWN = new Set([
  "not_allowed",
  "branch_label_invalid",
  "branch_label_brand",
  "head_label_invalid",
  "customer_label_invalid",
  "desk_label_invalid",
]);

/**
 * Saves the company's words from the Terminology screen (standard 6.1 §8.7, DL-3320). The database
 * door checks the Super Admin and every word again; this only shapes the request.
 */
export async function saveTerminology(
  input: unknown,
  requestKey: string,
): Promise<TerminologyResult> {
  const me = await getAccess();
  if (!me || me.kind !== "staff") return { ok: false, error: "not_allowed" };
  if (!input || typeof input !== "object") return { ok: false, error: "save_failed" };
  const a = input as Record<string, unknown>;
  const words: Record<string, string> = {};
  for (const k of TERM_KEYS) {
    const v = a[k];
    if (typeof v !== "string" || v.length > 40) return { ok: false, error: "save_failed" };
    words[k] = v.trim();
  }
  const db = await userClient();
  const { error } = await keyedRpc(
    db,
    "save_terminology",
    { p_words: words satisfies Record<keyof TermWords, string> },
    requestKey,
  );
  if (!error) return { ok: true };
  const hint = (error as { hint?: string }).hint ?? "";
  return { ok: false, error: KNOWN.has(hint) ? hint : "save_failed" };
}
