import Link from "next/link";
import { userClient } from "@/core/auth/supabase";
import { t } from "@/core/i18n";
import { bannerItems } from "../model";
import { loadMine } from "../server/data";
import { AnnouncementCard } from "./AnnouncementList";
import "./announcements.css";

/** Announcements shown at the top of every screen until read (at most three; the rest are on the list). */
export async function AnnouncementBanner({
  timeZone,
  listPath,
}: {
  timeZone: string;
  listPath: string;
}) {
  const db = await userClient();
  const waiting = bannerItems(await loadMine(db));
  if (waiting.length === 0) return null;
  const shown = waiting.slice(0, 3);
  return (
    <section className="ann-banner" aria-label={t("announcements.banner")}>
      {shown.map((a) => (
        <AnnouncementCard key={a.id} item={a} timeZone={timeZone} compact />
      ))}
      {waiting.length > shown.length ? (
        <p className="ann-more">
          {t("announcements.moreWaiting", { count: waiting.length - shown.length })}{" "}
          <Link href={listPath}>{t("announcements.openList")}</Link>
        </p>
      ) : null}
    </section>
  );
}
