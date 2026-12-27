import "server-only";
import type { StaffAccess } from "@/core/auth/access";
import { getFormats } from "@/core/regional/server";

/** The end of the grace period in the company's words; it shares the frame's one read of them. */
export async function twoFactorWhen(me: StaffAccess): Promise<string> {
  return me.twoFactor ? (await getFormats(me.tenantId)).dateTime(me.twoFactor.startsAt) : "";
}
