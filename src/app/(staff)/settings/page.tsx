import { redirect } from "next/navigation";
import { requireStaff } from "@/core/auth/access";
import { firstSettingsHref } from "@/modules/settings/server/frame";

/**
 * Settings has no page of its own (standard 6.1 §8.1: Master Settings and Rule Settings are
 * headings, never pages). It opens the first screen the person may view; someone who may view
 * none goes home (§8.4). Personal preferences live on My profile, outside Settings.
 */
export default async function SettingsIndex() {
  const me = await requireStaff();
  redirect((await firstSettingsHref(me)) ?? "/");
}
