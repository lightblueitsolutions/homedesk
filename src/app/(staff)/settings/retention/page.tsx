import type { Metadata } from "next";
import { leaveSetting } from "@/modules/settings/server/frame";
import { notFound } from "next/navigation";
import { t } from "@/core/i18n";
import { requireStaff } from "@/core/auth/access";
import { userClient } from "@/core/auth/supabase";
import { formatDateTime } from "@/modules/customers/components/format";
import { loadMoneySettings } from "@/modules/money/server/data";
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
  const [settings, company] = await Promise.all([
    loadRetentionSettings(db, me.tenantId),
    loadMoneySettings(db, me.tenantId),
  ]);
  if (!settings) notFound();
  return (
    <RetentionScreen
      initial={settings}
      lastRunText={settings.lastRunAt ? formatDateTime(settings.lastRunAt, company.timeZone) : null}
      preview={previewRetention}
      save={saveRetention}
    />
  );
}
