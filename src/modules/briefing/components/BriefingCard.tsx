"use client";

import Link from "next/link";
import { Icon } from "@/core/ui";
import { t } from "@/core/i18n";
import { useFormats } from "@/core/regional/RegionalProvider";
import { PanelHead } from "@/modules/today/components/HomePanels";
import { briefingHref, openDayHref, totalsOf, type Briefing } from "../model";

/** The morning briefing on Today: days not closed first, then the day before in one line. */
export function BriefingCard({
  briefing,
  branchId,
}: {
  briefing: Briefing;
  /** The location picked on Today; none means all of the person's. */
  branchId: string | null;
}) {
  const f = useFormats();
  const branches = briefing.branches.filter((b) => !branchId || b.id === branchId);
  const open = briefing.not_closed.filter((o) => !branchId || o.branch_id === branchId);
  const totals = totalsOf(branches);
  if (!totals && !open.length) return null;
  return (
    <section className="today-home__panel" aria-labelledby="today-briefing">
      <PanelHead
        id="today-briefing"
        title={t("briefing.title")}
        dot={open.length ? "alert" : undefined}
        aside={
          <Link className="today-home__text-link" href={briefingHref(briefing.day)}>
            <span>{t("briefing.card.open")}</span>
            <Icon name="chevronRight" size={16} />
          </Link>
        }
      />
      <div className="today-home__body today-home__body--rows">
        {open.length ? (
          <ul className="today-home__rows">
            {open.map((o) => (
              <li key={o.branch_id}>
                <Link href={openDayHref(o, o.days[0]!)} className="today-home__row">
                  <span className="today-home__row-main">
                    <b className="today-home__row-name">
                      {t("briefing.card.notClosed", { name: o.branch_name })}
                    </b>
                    <span className="today-home__row-meta">
                      {o.days.length === 1
                        ? f.day(o.days[0])
                        : t("briefing.card.notClosedDays", {
                            count: f.count(o.days.length),
                            n: o.days.length,
                            first: f.day(o.days[0]),
                          })}
                    </span>
                  </span>
                  <Icon name="chevronRight" size={16} />
                </Link>
              </li>
            ))}
          </ul>
        ) : null}
        {totals ? (
          <p className="today-home__empty">
            {totals.completed + totals.late + totals.cancelled === 0
              ? t("briefing.card.quiet", { planned: f.count(totals.planned) })
              : t("briefing.card.line", {
                  completed: f.count(totals.completed),
                  late: f.count(totals.late),
                  cancelled: f.count(totals.cancelled),
                  planned: f.count(totals.planned),
                })}
          </p>
        ) : null}
      </div>
    </section>
  );
}
