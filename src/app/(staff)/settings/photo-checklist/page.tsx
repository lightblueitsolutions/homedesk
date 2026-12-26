import { MayChange } from "@/core/ui/may-change";
import { maySetting } from "@/core/permissions/settings-access";
import type { Metadata } from "next";
import { requireScreen } from "@/modules/settings/server/frame";
import { t } from "@/core/i18n";

import { userClient } from "@/core/auth/supabase";
import { loadChecklistSettings } from "@/modules/field-extras/server/data";
import { saveChecklistItem } from "@/modules/field-extras/server/actions";
import { ChecklistSettingsScreen } from "@/modules/field-extras/ui/ChecklistSettingsScreen";

export const metadata: Metadata = {
  title: `${t("fieldExtras.checklist.title")} · ${t("shell.product.name")}`,
};

/** The photo checklist (Phase 3 section 12, DL-956 to DL-965): photos a job must have before a stage. */
export default async function PhotoChecklistPage() {
  const me = await requireScreen("photo_checklist", "/settings/photo-checklist");
  const { workspaces, items } = await loadChecklistSettings(await userClient());
  return (
    <MayChange ok={maySetting(me, "photo_checklist", "manage")} still>
      <ChecklistSettingsScreen workspaces={workspaces} items={items} save={saveChecklistItem} />
    </MayChange>
  );
}
