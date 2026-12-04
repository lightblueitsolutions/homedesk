"use server";

import { getAccess } from "@/core/auth/access";
import { userClient } from "@/core/auth/supabase";
import { isUuid, type HomePanels, type TodayBoard } from "@/modules/today/model";
import { loadToday } from "@/modules/today/server/data";
import { loadHomePanels } from "@/modules/today/server/home";

/** The board again, for the live refresh. A read only: it runs as the signed-in person. */
export async function refreshToday(input: unknown): Promise<TodayBoard | null> {
  const me = await getAccess();
  if (!me || me.kind !== "staff") return null;
  const branchId =
    input && typeof input === "object" ? (input as { branchId?: unknown }).branchId : null;
  if (branchId !== null && branchId !== undefined && !isUuid(branchId)) return null;
  return loadToday(await userClient(), (branchId as string | null | undefined) ?? null);
}

/** The home page panels again, for the same live refresh (DL-2140). Reads only, as the person. */
export async function refreshHomePanels(input: unknown): Promise<HomePanels | null> {
  const me = await getAccess();
  if (!me || me.kind !== "staff") return null;
  const branchId =
    input && typeof input === "object" ? (input as { branchId?: unknown }).branchId : null;
  if (branchId !== null && branchId !== undefined && !isUuid(branchId)) return null;
  const db = await userClient();
  const board = await loadToday(db, (branchId as string | null | undefined) ?? null);
  if (!board) return null;
  return loadHomePanels(db, me, (branchId as string | null | undefined) ?? null, board);
}
