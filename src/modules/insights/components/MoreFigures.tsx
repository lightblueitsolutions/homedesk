"use client";

import { Card, StatTile } from "@/core/ui";
import { t } from "@/core/i18n";
import { useFormats } from "@/core/regional/RegionalProvider";
import { choiceText, type Words } from "@/modules/reports/model";
import { num, type DashboardMore, type DashboardMoreGroup } from "../model";

type Money = (v: number | string) => string;
const k = "insights.dashboard.more";

/**
 * The figures beside the day's orders and sales (DL-5832): open orders by stage, late and cancelled
 * orders, cash not handed over, Pay Later, leads and ratings. Each type of location stands on its
 * own. A figure the person may not see was never sent, so it leaves no empty place.
 */
export function MoreFigures({
  more,
  fmt,
  words,
}: {
  more: DashboardMore;
  fmt: Money;
  words: Words;
}) {
  const formats = useFormats();
  const owed = more.pay_later;
  return (
    <>
      {more.groups.map((g) => (
        <Group
          key={g.type_label}
          group={g}
          title={
            more.groups.length > 1 ? t(`${k}.typeTitle`, { type: g.type_label }) : t(`${k}.title`)
          }
          fmt={fmt}
          words={words}
        />
      ))}
      {owed ? (
        <div className="insights-tiles">
          <StatTile
            label={t(`${k}.payLater`)}
            value={fmt(owed.owed)}
            caption={
              owed.customers > 0
                ? t(`${k}.payLaterHint`, {
                    count: owed.customers,
                    day: owed.oldest ? formats.date(owed.oldest) : "",
                  })
                : t(`${k}.payLaterNone`)
            }
          />
        </div>
      ) : null}
    </>
  );
}

function Group({
  group: g,
  title,
  fmt,
  words,
}: {
  group: DashboardMoreGroup;
  title: string;
  fmt: Money;
  words: Words;
}) {
  const formats = useFormats();
  return (
    <section className="insights-group" aria-label={title}>
      <h2 className="insights-group__title">{title}</h2>
      <div className="insights-tiles">
        <StatTile label={t(`${k}.salesToday`)} value={fmt(g.sales.today)} />
        <StatTile label={t(`${k}.salesWeek`)} value={fmt(g.sales.week)} />
        <StatTile
          label={t(`${k}.salesMonth`)}
          value={fmt(g.sales.month)}
          caption={t(`${k}.salesHint`)}
        />
        <StatTile
          label={t(`${k}.late`)}
          value={formats.count(g.late)}
          caption={t(`${k}.lateHint`)}
        />
        {g.cash ? (
          <>
            <StatTile
              label={t(`${k}.cashHeld`)}
              value={fmt(g.cash.held)}
              caption={t(`${k}.cashHeldHint`)}
            />
            <StatTile
              label={t(`${k}.cashOverdue`)}
              value={fmt(g.cash.overdue)}
              caption={t(`${k}.cashOverdueHint`)}
            />
            <StatTile
              label={t(`${k}.cashDrivers`)}
              value={fmt(g.cash.drivers)}
              caption={t(`${k}.cashDriversHint`)}
            />
          </>
        ) : null}
        {g.leads ? (
          <StatTile
            label={t(`${k}.leads`)}
            value={formats.count(g.leads.entered)}
            caption={
              g.leads.rate === null
                ? undefined
                : t(`${k}.leadsRate`, { rate: formats.number(g.leads.rate, 1) })
            }
          />
        ) : null}
        {g.recurring ? (
          <StatTile
            label={t(`${k}.recurring`)}
            value={formats.count(g.recurring.active)}
            caption={t(`${k}.recurringHint`, {
              paused: g.recurring.paused,
              waiting: g.recurring.waiting,
              ending: g.recurring.ending,
            })}
          />
        ) : null}
        {g.ratings ? (
          <StatTile
            label={t(`${k}.ratings`)}
            value={
              g.ratings.average === null
                ? t(`${k}.noRatings`)
                : formats.number(g.ratings.average, 1)
            }
            caption={
              g.ratings.count > 0
                ? t(`${k}.ratingsHint`, { count: g.ratings.count, low: g.ratings.low })
                : undefined
            }
          />
        ) : null}
      </div>
      <div className="insights-grid">
        <Counts
          title={t(`${k}.stages`)}
          subtitle={t(`${k}.stagesHint`)}
          empty={t(`${k}.noStages`)}
          rows={g.stages.map((s) => ({
            name: `${s.workspace} · ${s.stage ?? t(`${k}.noStage`)}`,
            count: num(s.orders),
          }))}
        />
        <Counts
          title={t(`${k}.cancelled`)}
          subtitle={t(`${k}.cancelledHint`)}
          empty={t(`${k}.noCancelled`)}
          rows={g.cancelled.map((c) => ({
            name: choiceText("cancel_reason", c.reason, words),
            count: num(c.orders),
          }))}
        />
      </div>
    </section>
  );
}

/** A name and a number in each row, with a bar to compare them by eye. */
function Counts({
  title,
  subtitle,
  rows,
  empty,
}: {
  title: string;
  subtitle: string;
  rows: { name: string; count: number }[];
  empty: string;
}) {
  const formats = useFormats();
  const most = Math.max(1, ...rows.map((r) => r.count));
  return (
    <Card title={title} subtitle={subtitle}>
      {rows.length === 0 ? (
        <p className="insights-muted">{empty}</p>
      ) : (
        <ul className="insights-rows">
          {rows.map((r) => (
            <li key={r.name} className="insights-row">
              <div className="insights-row__top">
                <span className="insights-row__name">{r.name}</span>
                <span className="insights-row__value">{formats.count(r.count)}</span>
              </div>
              <div className="insights-bar" aria-hidden="true">
                <span
                  className="insights-bar__fill"
                  style={{ width: `${Math.max(2, Math.round((r.count / most) * 100))}%` }}
                />
              </div>
            </li>
          ))}
        </ul>
      )}
    </Card>
  );
}
