import "server-only";
import { cookies } from "next/headers";

/** The cookie that remembers the branch picked in the top bar (standard 6.1 section 9.2). */
export const ACTIVE_BRANCH_COOKIE = "hd_branch";

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

/**
 * The branch picked in the top bar, or null for "All". Only a branch the person works in counts;
 * anything else (an old pick, a branch taken away, a hand-made cookie) reads as "All". This is a
 * screen choice only: every read still goes through row level security, so a pick can never show
 * a branch the person may not see.
 */
export async function activeBranch(branchIds: readonly string[]): Promise<string | null> {
  const raw = (await cookies()).get(ACTIVE_BRANCH_COOKIE)?.value ?? "";
  return UUID.test(raw) && branchIds.includes(raw) ? raw : null;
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
