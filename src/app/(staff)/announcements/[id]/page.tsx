import type { Metadata } from "next";
import { notFound } from "next/navigation";
import { t } from "@/core/i18n";
import { requireStaff } from "@/core/auth/access";
import { userClient } from "@/core/auth/supabase";
import { loadMoneySettings } from "@/modules/money/server/data";
import { isUuid } from "@/modules/announcements/model";
import { loadReaders } from "@/modules/announcements/server/data";
import { ReadersScreen } from "@/modules/announcements/components/ReadersScreen";

export const metadata: Metadata = {
  title: `${t("announcements.title")} · ${t("shell.product.name")}`,
};

/** Who has read one announcement. Its sender and anyone who may send announcements only. */
export default async function AnnouncementReadersPage({
  params,
}: {
  params: Promise<{ id: string }>;
}) {
  const { id } = await params;
  if (!isUuid(id)) notFound();
  const me = await requireStaff();
  const db = await userClient();
  const [list, settings] = await Promise.all([
    loadReaders(db, id),
    loadMoneySettings(db, me.tenantId),
  ]);
  if (!list) notFound();
  return <ReadersScreen list={list} timeZone={settings.timeZone} />;
}
