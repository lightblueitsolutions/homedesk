import type { Metadata } from "next";
import { t } from "@/core/i18n";
import { requireStaff } from "@/core/auth/access";
import { userClient } from "@/core/auth/supabase";
import { loadChecklistSettings } from "@/modules/field-extras/server/data";
import { saveChecklistItem } from "@/modules/field-extras/server/actions";
import { ChecklistSettingsScreen } from "@/modules/field-extras/ui/ChecklistSettingsScreen";

export const dynamic = "force-dynamic";

export const metadata: Metadata = {
  title: `${t("fieldExtras.checklist.title")} · ${t("shell.product.name")}`,
};

/** The photo checklist (Phase 3 section 12, DL-956 to DL-965): photos a job must have before a stage. */
export default async function PhotoChecklistPage() {
  await requireStaff("access.manage_settings");
  const { workspaces, items } = await loadChecklistSettings(await userClient());
  return <ChecklistSettingsScreen workspaces={workspaces} items={items} save={saveChecklistItem} />;
}
