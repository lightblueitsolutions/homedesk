import "server-only";
import Link from "next/link";
import { cache, type ReactNode } from "react";
import { t } from "@/core/i18n";
import { requireStaff, type StaffAccess } from "@/core/auth/access";
import { companyPlan as readCompanyPlan } from "@/core/auth/company-plan";
import { userClient } from "@/core/auth/supabase";
import { withoutOffModules } from "@/core/nav/modules";
import { settingsItems, settingsTree, type SettingsTreeHead } from "@/core/nav/visible";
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
    me.isOwner ? "all" : Object.keys(me.permissions),
  );
  return settingsTree(items);
});

/** The first Settings screen the person may open, or null when they may open none (§8.4). */
export async function firstSettingsHref(me: StaffAccess): Promise<string | null> {
  const tree = await mySettingsTree(me);
  return tree[0]?.groups[0]?.items[0]?.href ?? null;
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
