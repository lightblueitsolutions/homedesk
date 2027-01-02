import "server-only";
import type { StaffAccess } from "@/core/auth/access";
import { getFormats } from "@/core/regional/server";

/** The end of the grace period in the company's words: one read more, only for a person who has the notice. */
export async function twoFactorWhen(me: StaffAccess): Promise<string> {
  return me.twoFactor ? (await getFormats(me.tenantId)).dateTime(me.twoFactor.startsAt) : "";
}
