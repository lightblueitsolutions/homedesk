import Link from "next/link";
import { t } from "@/core/i18n";
import { bannerItems } from "../model";
import { myAnnouncements } from "../server/data";
import { AnnouncementCardLater } from "./AnnouncementCardLater";
import "./announcements.css";

/** Announcements shown at the top of every screen until read (at most three; the rest are on the list). */
export async function AnnouncementBanner({ listPath }: { listPath: string }) {
  const waiting = bannerItems(await myAnnouncements());
  if (waiting.length === 0) return null;
  const shown = waiting.slice(0, 3);
  return (
    <section className="ann-banner" aria-label={t("announcements.banner")}>
      {shown.map((a) => (
        <AnnouncementCardLater key={a.id} item={a} compact />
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
