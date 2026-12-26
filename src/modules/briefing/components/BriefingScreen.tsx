import Link from "next/link";
import { Card, Icon, PageHeader } from "@/core/ui";
import { t } from "@/core/i18n";
import type { Formats } from "@/core/regional/bound";
import { shiftDay } from "@/modules/today/model";
import {
  briefingHref,
  COMPLAINTS_SHOWN,
  DAYS_BACK,
  groupsOf,
  isQuiet,
  openDayHref,
  type Briefing,
  type BriefingBranch,
  type Line,
  type LineGroup,
} from "../model";
import "./briefing.css";

/**
 * The morning briefing (Phase 2 section 11.6). What needs doing first: days nobody closed, then
 * follow-ups, then one card for each location. Every number opens its own list.
 */
export function BriefingScreen({
  briefing: b,
  formats: f,
}: {
  briefing: Briefing;
  formats: Formats;
}) {
  const isToday = b.day === b.today;
  return (
    <div className="app-stack brief">
      <PageHeader
        title={t("briefing.title")}
        breadcrumbs={[t("today.board.breadcrumb")]}
        meta={<span className="brief-muted">{f.day(b.day)}</span>}
        actions={
          <nav className="brief-days" aria-label={t("briefing.days")}>
            {b.day > shiftDay(b.today, -DAYS_BACK) ? (
              <Link className="brief-button" href={briefingHref(shiftDay(b.day, -1))}>
                {t("briefing.earlier")}
              </Link>
            ) : null}
            {!isToday ? (
              <Link className="brief-button" href={briefingHref(shiftDay(b.day, 1))}>
                {t("briefing.later")}
              </Link>
            ) : null}
          </nav>
        }
      />
      {b.not_closed.length ? (
        <Card title={t("briefing.notClosed.title")} subtitle={t("briefing.notClosed.about")}>
          <ul className="brief-open">
            {b.not_closed.map((o) => (
              <li key={o.branch_id}>
                <b>{o.branch_name}</b>
                <span className="brief-open__days">
                  {o.days.map((day) => (
                    <Link key={day} className="brief-button" href={openDayHref(o, day)}>
                      {f.day(day)}
                    </Link>
                  ))}
                </span>
              </li>
            ))}
          </ul>
        </Card>
      ) : null}
      {/* Bills to check come here with the bills milestone (DL-6013). */}
      {b.follow_ups !== undefined ? (
        <Link className="brief-line brief-line--wide" href="/follow-ups">
          <span className="brief-line__name">{t("briefing.followUps")}</span>
          <b className="brief-line__value">{f.count(b.follow_ups)}</b>
          <Icon name="chevronRight" size={16} />
        </Link>
      ) : null}
      <div className="brief-places">
        {b.branches.map((x) => (
          <Place key={x.id} branch={x} day={b.day} isToday={isToday} formats={f} />
        ))}
      </div>
    </div>
  );
}

/** Complaints stop at the length of their list, so the number is never more than the list shows. */
const countOf = (l: Line, f: Formats): string =>
  l.key === "complaints" && l.value > COMPLAINTS_SHOWN
    ? `${f.count(COMPLAINTS_SHOWN)}+`
    : f.count(l.value);

function groupTitle(g: LineGroup["key"], day: string, isToday: boolean, f: Formats): string {
  if (g === "now") return t("briefing.groups.now");
  const date = f.day(g === "before" ? shiftDay(day, -1) : day);
  if (!isToday) return date;
  return t(g === "before" ? "briefing.groups.yesterday" : "briefing.groups.today", { date });
}

function Place({
  branch: b,
  day,
  isToday,
  formats: f,
}: {
  branch: BriefingBranch;
  day: string;
  isToday: boolean;
  formats: Formats;
}) {
  const groups = groupsOf(b, day);
  return (
    <Card title={b.name}>
      {groups.length === 0 ? <p className="brief-muted">{t("briefing.nothingToShow")}</p> : null}
      {groups.map((g) => (
        <section key={g.key} className="brief-group">
          <h4 className="brief-group__title">{groupTitle(g.key, day, isToday, f)}</h4>
          {g.key === "before" && isQuiet(b) ? (
            <p className="brief-muted">{t("briefing.quiet")}</p>
          ) : null}
          <div className="brief-lines">
            {g.lines.map((l) => (
              <Link key={l.key} className="brief-line" href={l.href}>
                <span className="brief-line__name">{t(`briefing.lines.${l.key}`)}</span>
                <b className="brief-line__value">{l.isMoney ? f.money(l.value) : countOf(l, f)}</b>
              </Link>
            ))}
          </div>
          {g.key === "now" && b.holders?.length ? (
            <ul className="brief-holders" aria-label={t("briefing.holders.label")}>
              {b.holders.map((h, i) => (
                <li key={i}>
                  <span>
                    {h.name ?? t("reports.hiddenPerson")}
                    {h.kind === "driver" ? (
                      <span className="brief-muted"> {t("briefing.holders.driver")}</span>
                    ) : null}
                  </span>
                  <b>{f.money(h.amount)}</b>
                </li>
              ))}
            </ul>
          ) : null}
        </section>
      ))}
    </Card>
  );
}
