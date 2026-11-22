import type { Metadata } from "next";
import { t } from "@/core/i18n";
import { requireStaff } from "@/core/auth/access";
import { userClient } from "@/core/auth/supabase";
import { loadRecycleBin, loadSettings } from "@/modules/jobs/server/data";
import { RecycleBinScreen } from "@/modules/jobs/components/RecycleBinScreen";
import { restoreBinItem } from "../actions";

export const metadata: Metadata = {
  title: `${t("jobs.bin.title")} · ${t("shell.product.name")}`,
};

export default async function RecycleBinPage() {
  const me = await requireStaff("jobs.restore_recycle_bin");
  const db = await userClient();
  const [items, settings] = await Promise.all([loadRecycleBin(db), loadSettings(db, me.tenantId)]);
  return <RecycleBinScreen items={items} timeZone={settings.timeZone} restore={restoreBinItem} />;
}
