"use client";

import type { ReactNode } from "react";
import Link from "next/link";
import { t } from "@/core/i18n";
import { formatMoney } from "../model";
import { changePercent, type MoneyTiles, type PayLaterTile } from "../tiles";

/** The month's full name from the language file ("November"), the same on server and browser. */
const monthName = (day: string) =>
  t("money.charts.monthsLong").split(",")[Number(day.slice(5, 7)) - 1] ?? "";

/** A small line through the values, scaled to its own box (as the home page's figures). */
export function sparkPath(values: number[], width = 120, height = 30): string {
  if (values.length < 2) return "";
  const max = Math.max(...values);
  const min = Math.min(...values);
  const step = width / (values.length - 1);
  return values
    .map((v, i) => {
      const y = height - 3 - ((v - min) / (max - min || 1)) * (height - 8);
      return `${i ? "L" : "M"}${(i * step).toFixed(1)} ${y.toFixed(1)}`;
    })
    .join(" ");
}

/**
 * The money overview's four number tiles (prototype match, DL-2180 to DL-2185), drawn exactly as
 * the home page's figures (DL-2140). A tile whose figures the person may not read is left out.
 */
export function MoneyTilesRow({
  tiles,
  payLater,
  currency,
  customerSingular,
  customerPlural,
  allBranches = false,
}: {
  tiles: MoneyTiles | null | undefined;
  payLater: PayLaterTile | null | undefined;
  currency: string;
  customerSingular: string;
  customerPlural: string;
  /** "All branches" is chosen in the branch picker. */
  allBranches?: boolean;
}) {
  const money = (n: number) => formatMoney(n, currency);
  const items: ReactNode[] = [];

  if (tiles) {
    const change = changePercent(tiles.recorded, tiles.recordedPrev);
    const prev = monthName(tiles.prevStart);
    items.push(
      <Tile
        key="recorded"
        label={t("money.tiles.recorded")}
        value={money(tiles.recorded)}
        note={
          tiles.partial
            ? t("money.tiles.partial")
            : tiles.recordedPrev < 0
              ? t("money.tiles.recordedPrevAmount", {
                  month: prev,
                  amount: money(tiles.recordedPrev),
                })
              : change === null
                ? t("money.tiles.recordedNoPrev", { month: prev })
                : change === 0
                  ? t("money.tiles.recordedSame", { month: prev })
                  : t(change > 0 ? "money.tiles.recordedUp" : "money.tiles.recordedDown", {
                      percent: Math.abs(change),
                      month: prev,
                    })
        }
        tone={
          tiles.partial
            ? undefined
            : change && change > 0
              ? "up"
              : change && change < 0
                ? "down"
                : undefined
        }
        extra={tiles.tips ? t("money.tiles.tipsApart", { amount: money(tiles.tips) }) : undefined}
        viz={<Spark values={tiles.recordedDays} label={t("money.tiles.recordedTrend")} />}
      />,
    );
    const share = tiles.paidOrders
      ? Math.round((tiles.deliveryOrders / tiles.paidOrders) * 100)
      : null;
    items.push(
      <Tile
        key="delivery"
        label={t("money.tiles.delivery")}
        value={money(tiles.delivery)}
        note={
          tiles.partial
            ? t("money.tiles.partial")
            : share === null
              ? t("money.tiles.noOrders")
              : t("money.tiles.deliveryShare", { percent: share })
        }
        viz={<MiniBars values={tiles.deliveryDays} label={t("money.tiles.deliveryTrend")} />}
      />,
    );
  }

  if (payLater) {
    const who =
      payLater.customers === 1 ? customerSingular.toLowerCase() : customerPlural.toLowerCase();
    const note =
      !payLater.isOn && payLater.owed <= 0
        ? t("money.tiles.payLaterOff")
        : t("money.tiles.payLaterWho", { count: payLater.customers, who });
    items.push(
      <Tile
        key="paylater"
        label={t("money.tiles.payLater")}
        value={money(payLater.owed)}
        // Always named as the whole company: the person may see fewer branches than the company
        // has, and Pay Later is not kept per branch (review S2 of PR 115).
        note={t("money.tiles.wholeCompany", { note })}
        tone={payLater.owed > 0 ? "down" : undefined}
        alert={payLater.owed > 0}
        href="/money/pay-later"
        viz={
          payLater.limitUsed === null ? null : (
            <span
              className="money-tile__meter"
              role="img"
              aria-label={t("money.tiles.limitUsed", { percent: payLater.limitUsed })}
            >
              <i style={{ width: `${payLater.limitUsed}%` }} />
            </span>
          )
        }
      />,
    );
  }

  if (tiles) {
    items.push(
      <Tile
        key="advance"
        label={t("money.tiles.advance")}
        value={money(tiles.advance)}
        note={
          tiles.partial
            ? t("money.tiles.partial")
            : t("money.tiles.advanceOrders", { count: tiles.advanceOrders })
        }
        viz={<MiniBars values={tiles.advanceDays} label={t("money.tiles.advanceTrend")} />}
      />,
    );
  }

  if (!items.length) return null;
  return (
    <section className="money-tiles-wrap" aria-label={t("money.tiles.title")}>
      {tiles ? (
        <p className="money-tiles__period">
          {t(allBranches ? "money.tiles.periodBranches" : "money.tiles.period", {
            month: monthName(tiles.today),
          })}
        </p>
      ) : null}
      <div className="money-tiles" data-count={items.length}>
        {items}
      </div>
    </section>
  );
}

function Tile({
  label,
  value,
  note,
  extra,
  tone,
  alert,
  href,
  viz,
}: {
  label: string;
  value: string;
  note: string;
  /** A second line for a figure that is not part of the value. */
  extra?: string;
  tone?: "up" | "down";
  alert?: boolean;
  href?: string;
  viz: ReactNode;
}) {
  const body = (
    <>
      <span className="money-tile__label">{label}</span>
      <span className="money-tile__value" data-alert={alert ? "true" : undefined}>
        {value}
      </span>
      <span className="money-tile__note" data-tone={tone}>
        {note}
      </span>
      {extra ? <span className="money-tile__note">{extra}</span> : null}
      {viz}
    </>
  );
  return href ? (
    <Link className="money-tile" href={href}>
      {body}
    </Link>
  ) : (
    <div className="money-tile">{body}</div>
  );
}

function Spark({ values, label }: { values: number[]; label: string }) {
  const d = sparkPath(values);
  if (!d) return null;
  return (
    <svg
      className="money-tile__spark"
      viewBox="0 0 120 30"
      preserveAspectRatio="none"
      role="img"
      aria-label={`${label}: ${values.join(", ")}`}
    >
      <path className="money-tile__spark-area" d={`${d} L120 30 L0 30Z`} />
      <path className="money-tile__spark-line" d={d} />
    </svg>
  );
}

function MiniBars({ values, label }: { values: number[]; label: string }) {
  if (values.length < 2) return null;
  const top = Math.max(0, ...values);
  if (!(top > 0)) return null;
  return (
    <span className="money-tile__bars" role="img" aria-label={`${label}: ${values.join(", ")}`}>
      {values.map((v, i) => (
        <i
          key={i}
          className={i === values.length - 1 ? "is-today" : undefined}
          style={{ height: v > 0 ? `${Math.max(8, (v / top) * 100)}%` : "0", ["--i" as string]: i }}
        />
      ))}
    </span>
  );
}
