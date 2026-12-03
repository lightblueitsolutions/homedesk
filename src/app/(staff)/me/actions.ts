"use server";

import { getAccess } from "@/core/auth/access";
import { userClient } from "@/core/auth/supabase";

/**
 * Saves the signed-in person's own left menu colour. The database function changes only their
 * own profile and only this one setting (DL-325).
 */
export async function setRailTone(tone: unknown): Promise<boolean> {
  const me = await getAccess();
  if (!me || me.kind !== "staff" || (tone !== "dark" && tone !== "light")) return false;
  const db = await userClient();
  const { error } = await db.rpc("set_my_rail_tone", { p_tone: tone });
  return !error;
}

/**
 * Saves the signed-in person's own landing page (a name from the fixed list, or empty for the
 * usual home). The database checks that their role may open it (DL-1930).
 */
export async function setLandingPage(key: unknown): Promise<boolean> {
  const me = await getAccess();
  if (!me || me.kind !== "staff" || typeof key !== "string" || key.length > 41) return false;
  const db = await userClient();
  const { error } = await db.rpc("set_my_landing_page", { p_key: key === "" ? null : key });
  return !error;
}
