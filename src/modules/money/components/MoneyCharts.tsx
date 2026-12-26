"use client";

import { useState, type CSSProperties } from "react";
import { t } from "@/core/i18n";
import { niceMax, type ChartDay, type ChartSlice, type MoneyCharts } from "../charts";
import { useFormats } from "@/core/regional/RegionalProvider";

/** "4" for the axis, "Thu, 4 Dec" for the figures (business days are dates, not moments). */
const dayNumber = (day: string) => String(Number(day.slice(8, 10)));
/**
 * Written by hand from the language file, not by the browser's date formatter: the server and the
 * browser carry different formatter versions, and the page must read the same on both.
 */
function dayLong(day: string): string {
  const d = new Date(`${day}T00:00:00Z`);
  const weekday = t("money.charts.weekdays").split(",")[d.getUTCDay()] ?? "";
  const month = t("money.charts.months").split(",")[d.getUTCMonth()] ?? "";
  return t("money.charts.dayLong", { weekday, day: d.getUTCDate(), month });
}

/** The currency's sign, e.g. "₹"; a fixed table so server and browser always agree. */
const SIGNS: Record<string, string> = { INR: "₹", USD: "$", EUR: "€", GBP: "£", JPY: "¥" };
const currencySign = (currency: string) => SIGNS[currency] ?? `${currency} `;

/**
 * Short money for the scale and the ring's middle: "₹46K", "₹4.9L", "₹1.2Cr" (Indian units for
 * rupees, K/M/B otherwise). Worked out by hand for the same reason as dayLong.
 */
export function compactMoney(n: number, currency: string): string {
  const sign = n < 0 ? "-" : "";
  const v = Math.abs(n);
  const units: Array<[number, string]> =
    currency === "INR"
      ? [
          [1e7, "Cr"],
          [1e5, "L"],
          [1e3, "K"],
        ]
      : [
          [1e9, "B"],
          [1e6, "M"],
          [1e3, "K"],
        ];
  // Pick the unit from the rounded figure, so 99,999 reads "₹1L", not "₹100K".
  let body = String(Math.round(v));
  for (const [size, name] of units) {
    const r = Math.round((v / size) * 10) / 10;
    if (r >= 1) {
      body = `${String(r)}${name}`;
      break;
    }
  }
  return `${sign}${currencySign(currency)}${body}`;
}

const sliceName = (s: ChartSlice) => s.name ?? t("money.charts.otherModes");

/**
 * The money overview's two pictures (UI part C): money recorded each day, and how customers paid.
 * Figures only, already narrowed by the database to what the person may see. Each picture keeps a
 * written form beside it (the legend with amounts, and "Figures by day") so nothing is told by
 * colour alone.
 */
export function MoneyChartsPanel({
  charts,
  currency,
  customerPlural,
}: {
  charts: MoneyCharts | null;
  currency: string;
  customerPlural: string;
}) {
  if (!charts) {
    return (
      <p className="money-muted" role="status">
        {t("money.charts.unavailable")}
      </p>
    );
  }
  return (
    <div className="money-charts">
      <DailyBars charts={charts} currency={currency} />
      <PaidDonut charts={charts} currency={currency} customerPlural={customerPlural} />
    </div>
  );
}

function DailyBars({ charts, currency }: { charts: MoneyCharts; currency: string }) {
  const formats = useFormats();
  const [active, setActive] = useState<number | null>(null);
  const money = (n: number) => formats.money(n, currency);
  const days = charts.days;
  const top = niceMax(Math.max(0, ...days.map((d) => Math.max(0, d.cash) + Math.max(0, d.other))));
  const guides = [1, 0.75, 0.5, 0.25, 0];
  const hasMoney = days.some((d) => d.cash !== 0 || d.other !== 0 || d.tips !== 0);
  const shown = active === null ? null : (days[active] ?? null);

  return (
    <section
      className="money-panel money-chart money-chart--bars"
      aria-labelledby="money-chart-days"
    >
      <div className="money-panel__head">
        <h2 id="money-chart-days" className="money-panel__title">
          {t("money.charts.daysTitle")}
        </h2>
        <span className="money-panel__sub">{t("money.charts.daysSub", { days: days.length })}</span>
        <span className="money-chart__legend money-chart__legend--row">
          <span>
            <i className="money-chart__sw money-chart__sw--cash" aria-hidden="true" />
            {t("money.charts.cash")}
          </span>
          <span>
            <i className="money-chart__sw money-chart__sw--other" aria-hidden="true" />
            {t("money.charts.nonCash")}
          </span>
        </span>
      </div>
      {hasMoney ? (
        <>
          <div className="money-bars" aria-hidden="true" onMouseLeave={() => setActive(null)}>
            <div className="money-bars__scale">
              {guides.map((g) => (
                <span key={g} style={{ top: `${(1 - g) * 100}%` } as CSSProperties}>
                  {compactMoney(top * g, currency)}
                </span>
              ))}
            </div>
            <div className="money-bars__plot">
              {guides.map((g) => (
                <i
                  key={g}
                  className="money-bars__guide"
                  style={{ top: `${(1 - g) * 100}%` } as CSSProperties}
                />
              ))}
              {days.map((d, i) => (
                <DayColumn
                  key={d.date}
                  day={d}
                  index={i}
                  top={top}
                  active={active === i}
                  onEnter={() => setActive(i)}
                />
              ))}
              {shown && active !== null ? (
                <div
                  className="money-bars__tip"
                  // Anchored at the same share of its own width as the day is of the plot's, so
                  // the box always stays inside the chart at any width (review S2).
                  style={
                    {
                      left: `${((active + 0.5) / days.length) * 100}%`,
                      transform: `translateX(-${((active + 0.5) / days.length) * 100}%)`,
                    } as CSSProperties
                  }
                >
                  <b>{dayLong(shown.date)}</b>
                  <span>
                    <i className="money-chart__sw money-chart__sw--cash" />
                    {t("money.charts.cash")} <b className="money-num">{money(shown.cash)}</b>
                  </span>
                  <span>
                    <i className="money-chart__sw money-chart__sw--other" />
                    {t("money.charts.nonCash")} <b className="money-num">{money(shown.other)}</b>
                  </span>
                  <span>
                    {t("money.charts.total")} <b className="money-num">{money(shown.total)}</b>
                  </span>
                  {shown.tips !== 0 ? (
                    <span>
                      {t("money.charts.tips")} <b className="money-num">{money(shown.tips)}</b>
                    </span>
                  ) : null}
                </div>
              ) : null}
            </div>
            <div className="money-bars__days">
              {days.map((d) => (
                <span key={d.date}>{dayNumber(d.date)}</span>
              ))}
            </div>
          </div>
          {charts.tips !== 0 ? (
            <p className="money-muted">
              {t("money.charts.tipsApart", { amount: money(charts.tips) })}
            </p>
          ) : null}
          <details className="money-chart__figures">
            <summary>{t("money.charts.figures")}</summary>
            <ul className="money-chart__figure-list">
              {days.map((d) => (
                <li key={d.date}>
                  <span className="money-strong">{dayLong(d.date)}</span>
                  <span>
                    {t(d.tips !== 0 ? "money.charts.figureLineTips" : "money.charts.figureLine", {
                      cash: money(d.cash),
                      other: money(d.other),
                      total: money(d.total),
                      tips: money(d.tips),
                    })}
                  </span>
                </li>
              ))}
            </ul>
          </details>
        </>
      ) : (
        <p className="money-muted">{t("money.charts.empty", { days: days.length })}</p>
      )}
    </section>
  );
}

function DayColumn({
  day,
  index,
  top,
  active,
  onEnter,
}: {
  day: ChartDay;
  index: number;
  top: number;
  active: boolean;
  onEnter: () => void;
}) {
  // A day where refunds outweigh what came in draws as empty; its figures still show the minus.
  const cash = Math.max(0, day.cash);
  const other = Math.max(0, day.other);
  return (
    <div
      className={`money-bars__col${active ? " is-active" : ""}`}
      onMouseEnter={onEnter}
      style={{ "--i": index } as CSSProperties}
    >
      {other > 0 ? (
        <i
          className={`money-bars__seg money-bars__seg--other${cash > 0 ? "" : " is-base"}`}
          style={{ height: `${(other / top) * 100}%` }}
        />
      ) : null}
      {cash > 0 ? (
        <i
          className="money-bars__seg money-bars__seg--cash is-base"
          style={{ height: `${(cash / top) * 100}%` }}
        />
      ) : null}
    </div>
  );
}

const RING_R = 42;
const RING_C = 2 * Math.PI * RING_R;

function PaidDonut({
  charts,
  currency,
  customerPlural,
}: {
  charts: MoneyCharts;
  currency: string;
  customerPlural: string;
}) {
  const [active, setActive] = useState<string | null>(null);
  const formats = useFormats();
  const money = (n: number) => formats.money(n, currency);
  const slices = charts.slices;
  const ringTotal = slices.reduce((a, s) => a + s.amount, 0);
  const gap = slices.length > 1 ? 2 : 0;
  // Where each slice starts round the ring, worked out once (no counting during drawing).
  const starts = slices.map((_, i) =>
    slices.slice(0, i).reduce((a, s) => a + (s.amount / ringTotal) * RING_C, 0),
  );

  return (
    <section
      className="money-panel money-chart money-chart--ring"
      aria-labelledby="money-chart-paid"
    >
      <div className="money-panel__head">
        <h2 id="money-chart-paid" className="money-panel__title">
          {t("money.charts.paidTitle", { plural: customerPlural.toLowerCase() })}
        </h2>
        <span className="money-panel__sub">
          {t("money.charts.daysSub", { days: charts.days.length })}
        </span>
      </div>
      {ringTotal > 0 && charts.total > 0 ? (
        <div className="money-ring">
          <div className="money-ring__figure" aria-hidden="true">
            <svg className="money-ring__svg" width="140" height="140" viewBox="0 0 120 120">
              <circle className="money-ring__track" cx="60" cy="60" r={RING_R} />
              <g transform="rotate(-90 60 60)">
                {slices.map((s, i) => {
                  const length = (s.amount / ringTotal) * RING_C;
                  const dash = Math.max(0.5, length - gap);
                  return (
                    <circle
                      key={s.key}
                      className={`money-ring__seg money-chart__ink--${s.slot}${
                        active === s.key ? " is-active" : ""
                      }`}
                      cx="60"
                      cy="60"
                      r={RING_R}
                      strokeDasharray={`${dash} ${RING_C}`}
                      strokeDashoffset={-(starts[i] ?? 0)}
                      onMouseEnter={() => setActive(s.key)}
                      onMouseLeave={() => setActive(null)}
                    />
                  );
                })}
              </g>
            </svg>
            <div className="money-ring__middle">
              <b className="money-num">{compactMoney(charts.total, currency)}</b>
              <span>{t("money.charts.recorded")}</span>
            </div>
          </div>
          <ul className="money-chart__legend money-ring__legend">
            {slices.map((s) => (
              <li
                key={s.key}
                className={active === s.key ? "is-active" : undefined}
                onMouseEnter={() => setActive(s.key)}
                onMouseLeave={() => setActive(null)}
              >
                <i className={`money-chart__sw money-chart__bg--${s.slot}`} aria-hidden="true" />
                <span className="money-ring__name">{sliceName(s)}</span>
                <span className="money-ring__amount money-num">{money(s.amount)}</span>
                <b className="money-ring__pct money-num">
                  {t("money.charts.percent", { n: s.percent })}
                </b>
              </li>
            ))}
          </ul>
        </div>
      ) : (
        <p className="money-muted">{t("money.charts.empty", { days: charts.days.length })}</p>
      )}
    </section>
  );
}
