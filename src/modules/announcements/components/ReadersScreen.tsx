import Link from "next/link";
import { PageHeader } from "@/core/ui";
import { t } from "@/core/i18n";
import { formatClockTime, formatShortDate } from "@/core/dates";
import type { ReadList } from "../model";
import "./announcements.css";

/** Who has read one announcement (and who has not yet), for its sender. */
export function ReadersScreen({ list, timeZone }: { list: ReadList; timeZone: string }) {
  const done = list.readers.filter((r) => r.readAt !== null);
  const waiting = list.readers.filter((r) => r.readAt === null);
  const when = (iso: string) => {
    const d = new Date(iso);
    return `${formatShortDate(d, timeZone)} ${formatClockTime(d, timeZone)}`;
  };
  return (
    <div className="app-stack">
      <PageHeader title={list.title} breadcrumbs={[t("announcements.title")]} />
      <p className="ann-muted">
        <Link href="/announcements">{t("announcements.back")}</Link>
      </p>
      {list.others > 0 ? (
        <p className="ann-muted">{t("announcements.readers.others", { count: list.others })}</p>
      ) : null}
      <section className="ann-panel" aria-labelledby="ann-waiting-title">
        <h2 id="ann-waiting-title" className="ann-panel__title">
          {t(
            list.mustAcknowledge
              ? "announcements.readers.notAcknowledged"
              : "announcements.readers.notRead",
            {
              count: waiting.length,
            },
          )}
        </h2>
        {waiting.length === 0 ? (
          <p className="ann-muted">
            {t(
              list.others > 0
                ? "announcements.readers.nobodyWaitingHere"
                : "announcements.readers.nobodyWaiting",
            )}
          </p>
        ) : (
          <ul className="ann-readers">
            {waiting.map((r, i) => (
              <li key={`${r.name}-${i}`}>
                <span>{r.name}</span>
              </li>
            ))}
          </ul>
        )}
      </section>
      <section className="ann-panel" aria-labelledby="ann-done-title">
        <h2 id="ann-done-title" className="ann-panel__title">
          {t(
            list.mustAcknowledge
              ? "announcements.readers.acknowledged"
              : "announcements.readers.read",
            {
              count: done.length,
            },
          )}
        </h2>
        {done.length === 0 ? (
          <p className="ann-muted">{t("announcements.readers.nobodyYet")}</p>
        ) : (
          <ul className="ann-readers">
            {done.map((r, i) => (
              <li key={`${r.name}-${i}`}>
                <span>{r.name}</span>
                <span className="ann-muted">{r.readAt ? when(r.readAt) : ""}</span>
              </li>
            ))}
          </ul>
        )}
      </section>
    </div>
  );
}
