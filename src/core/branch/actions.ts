"use server";

import { cookies } from "next/headers";
import { getAccess } from "@/core/auth/access";
import { ACTIVE_BRANCH_COOKIE } from "./active";

/**
 * Remembers the branch picked in the top bar on this device (standard 6.1 section 9.2), or forgets
 * it for "All". Only one of the person's own branches is kept. Nothing is saved in the database.
 */
export async function setActiveBranch(branchId: unknown): Promise<boolean> {
  const me = await getAccess();
  if (!me || me.kind !== "staff") return false;
  const store = await cookies();
  if (branchId === null || branchId === "") {
    store.delete(ACTIVE_BRANCH_COOKIE);
    return true;
  }
  if (typeof branchId !== "string" || !me.branchIds.includes(branchId)) return false;
  store.set(ACTIVE_BRANCH_COOKIE, branchId, {
    httpOnly: true,
    sameSite: "lax",
    secure: process.env.NODE_ENV === "production",
    path: "/",
    maxAge: 60 * 60 * 24 * 180,
  });
  return true;
}
