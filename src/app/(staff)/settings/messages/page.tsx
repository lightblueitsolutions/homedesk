import type { Metadata } from "next";
import { t } from "@/core/i18n";
import { requireStaff } from "@/core/auth/access";
import { userClient } from "@/core/auth/supabase";
import { loadRatingSettings } from "@/modules/messaging/server/data";
import { saveRatingSettings, saveReviewLink } from "@/modules/messaging/server/actions";
import { RatingSettingsScreen } from "@/modules/messaging/components/RatingSettingsScreen";

export const dynamic = "force-dynamic";

export const metadata: Metadata = {
  title: `${t("messaging.settings.title")} · ${t("shell.product.name")}`,
};

/** Rating requests, the Google review prompt, who sees ratings, and branch review links. */
export default async function MessagingSettingsPage() {
  const me = await requireStaff("access.manage_settings");
  const initial = await loadRatingSettings(await userClient(), me.tenantId);
  return (
    <RatingSettingsScreen
      initial={initial}
      canEdit={me.isOwner}
      save={saveRatingSettings}
      saveLink={saveReviewLink}
    />
  );
}
