"use server";

import { getAccess } from "@/core/auth/access";
import { userClient } from "@/core/auth/supabase";
import { keyedRpc } from "@/core/idempotency/server";

/** The company's screen display switches the Owner changes from Settings. */
export interface CompanyDisplayInput {
  /** Standard 9.4: the date beside the top-bar clock. */
  clockShowDate: boolean;
  /** Standard 12.6: staff screens show phone numbers as their last four digits. */
  maskPhones: boolean;
}

/**
 * Saves the company's screen display switches. Owner only: checked here and again by the database
 * door, which runs as the person so row level security applies too. Audited by the database.
 */
export async function setCompanyDisplay(input: unknown, requestKey: string): Promise<boolean> {
  const me = await getAccess();
  if (!me || me.kind !== "staff" || !me.isOwner) return false;
  const v = input as Partial<CompanyDisplayInput> | null;
  if (
    !v ||
    typeof v !== "object" ||
    typeof v.clockShowDate !== "boolean" ||
    typeof v.maskPhones !== "boolean"
  )
    return false;
  const db = await userClient();
  const { error } = await keyedRpc(
    db,
    "set_company_display",
    { p_clock_show_date: v.clockShowDate, p_mask_phones: v.maskPhones },
    requestKey,
  );
  return !error;
}
