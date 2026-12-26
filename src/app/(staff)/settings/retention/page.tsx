import type { Metadata } from "next";
import { leaveSetting } from "@/modules/settings/server/frame";
import { notFound } from "next/navigation";
import { t } from "@/core/i18n";
import { requireStaff } from "@/core/auth/access";
import { userClient } from "@/core/auth/supabase";
import { getFormats } from "@/core/regional/server";
import { loadRetentionSettings } from "@/modules/retention/server/data";
import { previewRetention, saveRetention } from "@/modules/retention/server/actions";
import { RetentionScreen } from "@/modules/retention/ui/RetentionScreen";

export const metadata: Metadata = {
  title: `${t("retention.title")} · ${t("shell.product.name")}`,
};

/** Retention clean-up limits (Phase 3 section 16, DL-1700 to DL-1711): the Owner only. */
export default async function RetentionPage() {
  const me = await requireStaff();
  if (!me.isOwner) await leaveSetting(me, "/settings/retention");
  const db = await userClient();
  const [settings, formats] = await Promise.all([
    loadRetentionSettings(db, me.tenantId),
    getFormats(me.tenantId),
  ]);
  if (!settings) notFound();
  return (
    <RetentionScreen
      initial={settings}
      lastRunText={settings.lastRunAt ? formats.dateTime(settings.lastRunAt) : null}
      preview={previewRetention}
      save={saveRetention}
    />
  );
}
