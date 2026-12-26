import type { Metadata } from "next";
import { t } from "@/core/i18n";
import { requireStaff } from "@/core/auth/access";
import { userClient } from "@/core/auth/supabase";
import { loadRecycleBin } from "@/modules/jobs/server/data";
import { RecycleBinScreen } from "@/modules/jobs/components/RecycleBinScreen";
import { restoreBinItem } from "../actions";

export const metadata: Metadata = {
  title: `${t("jobs.bin.title")} · ${t("shell.product.name")}`,
};

export default async function RecycleBinPage() {
  await requireStaff("jobs.restore_recycle_bin");
  const db = await userClient();
  const items = await loadRecycleBin(db);
  return <RecycleBinScreen items={items} restore={restoreBinItem} />;
}
