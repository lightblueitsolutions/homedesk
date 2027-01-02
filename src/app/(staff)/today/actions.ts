"use server";

import { getAccess } from "@/core/auth/access";
import { userClient } from "@/core/auth/supabase";
import { isUuid, parseDay, type HomePanels, type TodayBoard } from "@/modules/today/model";
import { loadToday } from "@/modules/today/server/data";
import type { Briefing } from "@/modules/briefing/model";
import { loadBriefingCard } from "@/modules/briefing/server/data";
import { loadHomePanels, startHome } from "@/modules/today/server/home";

/** The board again, for the live refresh. A read only: it runs as the signed-in person. */
export async function refreshToday(input: unknown): Promise<TodayBoard | null> {
  const me = await getAccess();
  if (!me || me.kind !== "staff") return null;
  const branchId =
    input && typeof input === "object" ? (input as { branchId?: unknown }).branchId : null;
  if (branchId !== null && branchId !== undefined && !isUuid(branchId)) return null;
  return loadToday(await userClient(), (branchId as string | null | undefined) ?? null);
}

/**
 * The board and the home page panels again in one read, for the live refresh (DL-2140). Reads
 * only, as the person. The last answer's past-day order counts are reused, so only today is
 * counted again; they are display figures the person already had.
 */
export async function refreshHome(
  input: unknown,
): Promise<{ board: TodayBoard; panels: HomePanels; briefing: Briefing | null } | null> {
  const me = await getAccess();
  if (!me || me.kind !== "staff") return null;
  const a = input && typeof input === "object" ? (input as Record<string, unknown>) : {};
  const branchId = a.branchId ?? null;
  if (branchId !== null && !isUuid(branchId)) return null;
  const db = await userClient();
  const known = knownOrders(a.knownOrders);
  const started = startHome(db, branchId, known);
  const briefingRead = loadBriefingCard(db);
  const board = await loadToday(db, branchId);
  if (!board) return null;
  const [panels, briefing] = await Promise.all([
    loadHomePanels(db, me, branchId, board, known, started),
    briefingRead,
  ]);
  return { board, panels, briefing };
}

function knownOrders(v: unknown): HomePanels["orders"] {
  if (!Array.isArray(v) || v.length > 8) return null;
  const ok = v.every(
    (d) =>
      d &&
      typeof d === "object" &&
      parseDay((d as { day?: unknown }).day) !== null &&
      Number.isInteger((d as { count?: unknown }).count) &&
      (d as { count: number }).count >= 0,
  );
  return ok ? (v as Array<{ day: string; count: number }>) : null;
}
