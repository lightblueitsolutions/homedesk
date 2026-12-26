import type { Metadata } from "next";
import { t } from "@/core/i18n";
import { requireStaff } from "@/core/auth/access";
import { userClient } from "@/core/auth/supabase";
import { loadMine } from "@/modules/announcements/server/data";
import { AnnouncementList } from "@/modules/announcements/components/AnnouncementList";
import "@/modules/announcements/components/announcements.css";

export const metadata: Metadata = {
  title: `${t("announcements.title")} · ${t("shell.product.name")}`,
};

/** Field staff: the announcements addressed to me, on the phone (Phase 3 section 11). */
export default async function FieldAnnouncementsPage() {
  await requireStaff();
  const db = await userClient();
  const mine = await loadMine(db);
  return (
    <div className="app-stack">
      <h1 className="ann-panel__title">{t("announcements.title")}</h1>
      <AnnouncementList items={mine} />
    </div>
  );
}
