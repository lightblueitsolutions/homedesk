import type { Metadata } from "next";
import { requireSetting } from "@/modules/settings/server/frame";
import { t } from "@/core/i18n";

import { userClient } from "@/core/auth/supabase";
import { loadRatingSettings } from "@/modules/messaging/server/data";
import { saveRatingSettings, saveReviewLink } from "@/modules/messaging/server/actions";
import { RatingSettingsScreen } from "@/modules/messaging/components/RatingSettingsScreen";

export const metadata: Metadata = {
  title: `${t("messaging.settings.title")} · ${t("shell.product.name")}`,
};

/** Rating requests, the Google review prompt, who sees ratings, and branch review links. */
export default async function MessagingSettingsPage() {
  const me = await requireSetting("access.manage_settings", "/settings/messages");
  const initial = await loadRatingSettings(await userClient(), me.tenantId, me.branchIds);
  return (
    <RatingSettingsScreen
      initial={initial}
      canEdit={me.isOwner}
      save={saveRatingSettings}
      saveLink={saveReviewLink}
    />
  );
}
