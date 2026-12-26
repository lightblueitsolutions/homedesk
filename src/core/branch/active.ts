import "server-only";
import { cache } from "react";
import { cookies } from "next/headers";
import { userClient } from "@/core/auth/supabase";

/** The cookie that remembers the branch picked in the top bar (standard 6.1 section 9.2). */
export const ACTIVE_BRANCH_COOKIE = "hd_branch";

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

/**
 * The branch this device remembers from the top bar, or null for "All". Only a branch the person
 * works in counts; anything else (a branch taken away, a hand-made cookie) reads as "All". It may
 * since have been closed: use activeBranch unless the open branches are read anyway.
 */
export async function rememberedBranch(branchIds: readonly string[]): Promise<string | null> {
  const raw = (await cookies()).get(ACTIVE_BRANCH_COOKIE)?.value ?? "";
  return UUID.test(raw) && branchIds.includes(raw) ? raw : null;
}

/** Whether a branch is open, read once per request and only for people who picked one. */
const isOpen = cache(async (id: string): Promise<boolean> => {
  const db = await userClient();
  const { data } = await db
    .from("branches")
    .select("id")
    .eq("id", id)
    .eq("is_active", true)
    .maybeSingle();
  return !!data;
});

/**
 * The branch picked in the top bar, or null for "All". A branch closed since it was picked reads
 * as "All", as the picker shows it. This is a screen choice only: every read still goes through
 * row level security, so a pick can never show a branch the person may not see.
 */
export async function activeBranch(branchIds: readonly string[]): Promise<string | null> {
  const id = await rememberedBranch(branchIds);
  return id && (await isOpen(id)) ? id : null;
}

/**
 * The branch a page shows: the one in its own address (?b=) when given, else the top-bar pick.
 * "all" in the address means every branch, whatever the pick.
 */
export async function pageBranch(
  fromAddress: string | undefined,
  branchIds: readonly string[],
): Promise<string | undefined> {
  if (fromAddress === "all") return undefined;
  if (fromAddress) return fromAddress;
  return (await activeBranch(branchIds)) ?? undefined;
}
