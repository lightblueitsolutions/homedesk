import type { Metadata } from "next";
import { t } from "@/core/i18n";
import { PageHeader } from "@/core/ui";
import { requireStaff } from "@/core/auth/access";
import { userClient } from "@/core/auth/supabase";
import { loadMoneySettings } from "@/modules/money/server/data";
import { loadAudience, loadMine, loadSent } from "@/modules/announcements/server/data";
import { AnnouncementList } from "@/modules/announcements/components/AnnouncementList";
import { ComposeForm } from "@/modules/announcements/components/ComposeForm";
import { SentList } from "@/modules/announcements/components/SentList";
import "@/modules/announcements/components/announcements.css";

export const metadata: Metadata = {
  title: `${t("announcements.title")} · ${t("shell.product.name")}`,
};

/**
 * Announcements (Phase 3 section 11). Everyone sees what is addressed to them; anyone who may send
 * also gets the form and the list of what they follow, with who has read each one.
 */
export default async function AnnouncementsPage() {
  const me = await requireStaff();
  const db = await userClient();
  const [settings, mine, audience] = await Promise.all([
    loadMoneySettings(db, me.tenantId),
    loadMine(db),
    loadAudience(db),
  ]);
  const sent = audience ? await loadSent(db) : [];
  return (
    <div className="app-stack">
      <PageHeader title={t("announcements.title")} />
      <section className="ann-panel" aria-labelledby="ann-mine-title">
        <h2 id="ann-mine-title" className="ann-panel__title">
          {t("announcements.mine.title")}
        </h2>
        <AnnouncementList items={mine} timeZone={settings.timeZone} />
      </section>
      {audience ? <ComposeForm audience={audience} timeZone={settings.timeZone} /> : null}
      {audience ? <SentList items={sent} timeZone={settings.timeZone} /> : null}
    </div>
  );
}
