import "server-only";
import Link from "next/link";
import { cache, type ReactNode } from "react";
import { t } from "@/core/i18n";
import { redirect } from "next/navigation";
import { can, requireStaff, type StaffAccess } from "@/core/auth/access";
import { maySetting } from "@/core/permissions/settings-access";
import { companyPlan as readCompanyPlan } from "@/core/auth/company-plan";
import { userClient } from "@/core/auth/supabase";
import { withoutOffModules } from "@/core/nav/modules";
import {
  menuAccessOf,
  settingsItems,
  settingsTree,
  type SettingsTreeHead,
} from "@/core/nav/visible";
import { moduleRegistries } from "@/modules/registry.generated";
import { loadSetup } from "@/modules/setup/server/data";
import { SettingsFrame } from "../components/SettingsMenu";

/** The company plan, read once per request however many Settings frames ask for it. */
const companyPlan = cache(readCompanyPlan);

/** The Settings menu the signed-in person may see (standard 6.1 §8.4: View only), once per request. */
export const mySettingsTree = cache(async (me: StaffAccess): Promise<SettingsTreeHead[]> => {
  const plan = await companyPlan();
  const items = settingsItems(
    withoutOffModules(
      moduleRegistries.flatMap((r) => r.nav),
      plan?.modulesOff ?? [],
    ),
    menuAccessOf(me.isOwner, me.permissions),
  );
  return settingsTree(items);
});

/** The first Settings screen the person may open, or null when they may open none (§8.4). */
export async function firstSettingsHref(me: StaffAccess): Promise<string | null> {
  const tree = await mySettingsTree(me);
  return tree[0]?.groups[0]?.items[0]?.href ?? null;
}

/**
 * Opens a Settings screen only for someone holding its permission. Anyone else lands on the first
 * Settings screen they may view, never on a "no access" page; with none, on the home page
 * (standard 6.1 §8.4, DL-3230). `self` is the screen's own address, so a screen never sends a
 * person back to itself. Checking here is not the guard: the database checks every read and save.
 */
export async function requireSetting(permission: string, self: string): Promise<StaffAccess> {
  const me = await requireStaff();
  if (can(me, permission)) return me;
  return leaveSetting(me, self);
}

/**
 * Opens a Settings screen that has its own keys (standard 6.1 §8.5): the screen's View, Create/Edit
 * or Delete key, or the key that already gave it. Anyone else lands as requireSetting says.
 */
export async function requireScreen(screen: string, self: string): Promise<StaffAccess> {
  const me = await requireStaff();
  if (maySetting(me, screen, "view")) return me;
  return leaveSetting(me, self);
}

/** Sends someone who may not open this Settings screen to the first one they may (§8.4). */
export async function leaveSetting(me: StaffAccess, self: string): Promise<never> {
  const first = await firstSettingsHref(me);
  redirect(first && first !== self ? first : "/");
}

/**
 * Wraps a Settings screen in the Settings menu (DL-3301). Used by the /settings layout and by the
 * layouts of Settings screens that keep their own older address (/staff, /branches, /activity,
 * /earnings/rules, /money/pay-later/settings, /customers/flags), so every screen sits in the same
 * frame without moving any address (§8.9: rename and move only).
 */
export async function SettingsShell({ children }: { children: ReactNode }) {
  const me = await requireStaff();
  const tree = await mySettingsTree(me);
  // The Owner is reminded of an unfinished setup wizard here (it used to be a row on the old page).
  let notice: ReactNode = null;
  if (me.isOwner) {
    const setup = await loadSetup(await userClient(), me.tenantId);
    if (!setup.finished)
      notice = (
        <p className="sf-notice" role="status">
          <span>{t("settings.screens6.finishSetup")}</span>
          <Link href="/setup" className="hd-focusable">
            {t("settings.screens6.finishSetupLink")}
          </Link>
        </p>
      );
  }
  return (
    <SettingsFrame tree={tree} notice={notice}>
      {children}
    </SettingsFrame>
  );
}
