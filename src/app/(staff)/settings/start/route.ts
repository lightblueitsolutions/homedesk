import { redirect } from "next/navigation";
import { requireStaff } from "@/core/auth/access";
import { firstSettingsHref } from "@/modules/settings/server/frame";

/**
 * /settings opened by its address (a bookmark, a typed address, a refresh), given here by the
 * rewrite in next.config.ts (DL-5745). It answers with the redirect itself. The page of the same
 * address sends a loading screen first, so the browser had to fetch all of the code before it could
 * go on. A press on Settings in the menu still goes to that page, which has its code already.
 */
export async function GET() {
  const me = await requireStaff();
  redirect((await firstSettingsHref(me)) ?? "/");
}
