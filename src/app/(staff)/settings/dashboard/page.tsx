import type { Metadata } from "next";
import { leaveSetting } from "@/modules/settings/server/frame";

import { t } from "@/core/i18n";
import { requireStaff } from "@/core/auth/access";
import { userClient } from "@/core/auth/supabase";
import { loadDashboardAccess } from "@/modules/insights/server/data";
import { DashboardAccessScreen } from "@/modules/insights/components/DashboardAccessScreen";
import "@/modules/insights/components/insights.css";
import { createViewerRole, reloadDashboardAccess, setRoleKey } from "../../dashboard/actions";

export const metadata: Metadata = {
  title: `${t("insights.access.title")} · ${t("shell.product.name")}`,
};

/** Dashboard access (DL-355): the Owner only. */
export default async function DashboardAccessPage() {
  const me = await requireStaff();
  if (!me.isOwner) await leaveSetting(me, "/settings/dashboard");
  const access = await loadDashboardAccess(await userClient());
  if (!access) return <p className="app-empty">{t("insights.dashboard.failed")}</p>;
  return (
    <DashboardAccessScreen
      initial={access}
      actions={{ setRoleKey, createViewerRole, reload: reloadDashboardAccess }}
    />
  );
}
