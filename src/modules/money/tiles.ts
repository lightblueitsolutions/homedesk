// The four number tiles on the money overview (UI part C, DL-2180 to DL-2185). Recorded, Pay on
// delivery and Advance taken come added up by day from the shared money figures (DL-5853), the same
// ones as the pictures, the reports and the day-end close. Pay Later open comes from the Pay Later
// list's own totals. Nothing new is stored.

import { addDays } from "./charts";

/** This month and the one before, added up by the database (public.money_overview_days). */
export interface MonthFigures {
  /** Days with payments only, from the first of last month to today. */
  days: Array<{
    business_date: string;
    /** Money that came in, refunds and corrections taken off, tips not counted. */
    received: number | string;
    tips: number | string;
    /** The part of it paid on or after delivery, and the part paid in advance. */
    delivery: number | string;
    advance: number | string;
  }>;
  /** Orders of this month whose payments of that kind, corrections included, are above zero. */
  delivery_orders: number;
  advance_orders: number;
  paid_orders: number;
}

export interface MoneyTiles {
  /** YYYY-MM-DD: the first day of this month and today (company time zone). */
  monthStart: string;
  today: string;
  /** The first day of last month and the day there that matches today (DL-2181). */
  prevStart: string;
  prevSameDay: string;
  /** Money that came in this month so far: refunds and corrections taken off, tips not counted. */
  recorded: number;
  /** Tips of the same days, corrections included. Shown beside Recorded, never inside it. */
  tips: number;
  /** The same, for last month up to the same day. */
  recordedPrev: number;
  /** Per day of this month so far (oldest first), for the small line. */
  recordedDays: number[];
  /** Money taken on or after delivery this month (final payments), corrections included. */
  delivery: number;
  deliveryDays: number[];
  /** Orders with a final payment this month, and orders with any final or advance payment. */
  deliveryOrders: number;
  paidOrders: number;
  /** Advance payments this month, corrections included, and the orders they cover. */
  advance: number;
  advanceDays: number[];
  advanceOrders: number;
}

/** Pay Later totals for the tile: the whole company (Pay Later is not kept per branch). */
export interface PayLaterTile {
  owed: number;
  customers: number;
  /** Share of the owing customers' limits in use, 0 to 100; null when no limits are set. */
  limitUsed: number | null;
  isOn: boolean;
}

const round2 = (n: number) => Math.round(n * 100) / 100;
const num = (v: number | string | undefined | null) => {
  const n = typeof v === "string" ? Number(v) : (v ?? 0);
  return Number.isFinite(n) ? n : 0;
};

/** The first day of the month of `day`. */
export const monthStartOf = (day: string) => `${day.slice(0, 8)}01`;

/** The first day of the month before `day`'s month. */
export function prevMonthStartOf(day: string): string {
  const d = new Date(`${monthStartOf(day)}T00:00:00Z`);
  d.setUTCMonth(d.getUTCMonth() - 1);
  return d.toISOString().slice(0, 10);
}

/**
 * The day of last month that matches `day`: the same day number, or last month's last day when
 * it is shorter (31 March compares with 28 or 29 February).
 */
export function prevSameDayOf(day: string): string {
  const start = prevMonthStartOf(day);
  const lastOfPrev = addDays(monthStartOf(day), -1);
  const same = addDays(start, Number(day.slice(8, 10)) - 1);
  return same < lastOfPrev ? same : lastOfPrev;
}

/**
 * The three payment tiles: this month so far, day by day, and last month up to the same day. What
 * counts as money received, a tip, paid on delivery or an advance is decided in the database.
 */
export function buildMoneyTiles(month: MonthFigures, today: string): MoneyTiles {
  const monthStart = monthStartOf(today);
  const prevStart = prevMonthStartOf(today);
  const prevSameDay = prevSameDayOf(today);
  const sum = (xs: number[]) => round2(xs.reduce((a, v) => a + v, 0));
  const byDate = new Map(month.days.map((d) => [d.business_date, d]));
  const thisMonth = Array.from({ length: Number(today.slice(8, 10)) }, (_, i) =>
    byDate.get(addDays(monthStart, i)),
  );
  const recordedDays = thisMonth.map((d) => round2(num(d?.received)));
  const deliveryDays = thisMonth.map((d) => round2(num(d?.delivery)));
  const advanceDays = thisMonth.map((d) => round2(num(d?.advance)));
  return {
    monthStart,
    today,
    prevStart,
    prevSameDay,
    recorded: sum(recordedDays),
    tips: sum(thisMonth.map((d) => num(d?.tips))),
    recordedPrev: sum(
      month.days
        .filter((d) => d.business_date >= prevStart && d.business_date <= prevSameDay)
        .map((d) => num(d.received)),
    ),
    recordedDays,
    delivery: sum(deliveryDays),
    deliveryDays,
    deliveryOrders: month.delivery_orders,
    paidOrders: month.paid_orders,
    advance: sum(advanceDays),
    advanceDays,
    advanceOrders: month.advance_orders,
  };
}

/** Whole-number change from `before` to `now`; null when there is nothing to compare with. */
export function changePercent(now: number, before: number): number | null {
  if (!(before > 0)) return null;
  return Math.round(((now - before) / before) * 100);
}

/** Pay Later list totals to the tile's figures (the list's rows never leave the server). */
export function payLaterTile(
  list: {
    total_owed: number | string;
    customers_owing: number;
    is_on: boolean;
    rows?: Array<{ balance?: number | string; limit?: number | string | null }>;
  } | null,
): PayLaterTile | null {
  if (!list) return null;
  const owing = (list.rows ?? []).filter((r) => num(r.balance) > 0);
  // The share is worked out over the same listed rows on both sides (the list shows at most 500).
  const limits = owing.reduce((a, r) => a + Math.max(0, num(r.limit)), 0);
  const listed = owing.reduce((a, r) => a + num(r.balance), 0);
  return {
    owed: round2(num(list.total_owed)),
    customers: Number(list.customers_owing) || 0,
    limitUsed: limits > 0 ? Math.min(100, Math.round((listed / limits) * 100)) : null,
    isOn: Boolean(list.is_on),
  };
}
