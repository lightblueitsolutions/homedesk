import type { Metadata } from "next";
import { t } from "@/core/i18n";
import { requireStaff } from "@/core/auth/access";
import { userClient } from "@/core/auth/supabase";
import { loadSettings } from "@/modules/jobs/server/data";
import { JobSettingsScreen } from "@/modules/jobs/components/JobSettingsScreen";
import { saveJobSettings } from "../../jobs/actions";
import "@/modules/jobs/components/jobs.css";

export const dynamic = "force-dynamic";

export const metadata: Metadata = {
  title: `${t("jobs.settings.title")} · ${t("shell.product.name")}`,
};

/** Company job rules. Everyone with "Manage settings" sees them; only the Owner changes them. */
export default async function JobSettingsPage() {
  const me = await requireStaff("access.manage_settings");
  const s = await loadSettings(await userClient(), me.tenantId);
  return (
    <JobSettingsScreen
      autoCancelAt={s.autoCancelAt}
      isCompletionAssignedOnly={s.isCompletionAssignedOnly}
      canEdit={me.isOwner}
      save={saveJobSettings}
    />
  );
}
