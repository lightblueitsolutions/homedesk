// The four number tiles on the money overview (UI part C, DL-2180 to DL-2185): Recorded, Pay on
// delivery and Advance taken are worked out here from the same payment rows as the pictures
// (read as the signed-in person, narrowed to the overview's branches). Pay Later open comes from
// the Pay Later list's own totals. Nothing new is stored; money is only added up.

import { addDays, type ChartPaymentRow } from "./charts";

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
  /** True when the read stopped at its row limit: the tiles may show less than all (DL-2185). */
  partial: boolean;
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

/** The earliest business day the tiles and the pictures need. */
export const tilesFrom = (today: string) => prevMonthStartOf(today);

type Kind =
  | "advance"
  | "final"
  | "refund"
  | "correction_plus"
  | "correction_minus"
  | "pay_later_settlement"
  | "tip"
  | "membership_sale";

/**
 * Builds the three payment tiles from the rows of last month's start to today. `notMoney` are the
 * modes that bring no money in (Pay Later, points, prepaid balance; DL-5245): left out of every
 * figure. Recorded counts all other money, settled Pay Later balances and sold packages included.
 * Tips are added up on their own (DL-5250). An order counts while its payments of that kind,
 * corrections included, are above zero. `originals` are the kinds of older payments that rows here
 * correct, so a tip or advance of months ago put right today is still a tip or an advance.
 */
export function buildMoneyTiles(
  rows: ChartPaymentRow[],
  today: string,
  opts: {
    partial?: boolean;
    notMoney?: ReadonlySet<string>;
    originals?: ReadonlyMap<string, string>;
  } = {},
): MoneyTiles {
  const monthStart = monthStartOf(today);
  const prevStart = prevMonthStartOf(today);
  const prevSameDay = prevSameDayOf(today);
  const dayCount = Number(today.slice(8, 10));
  const index = (day: string) => Number(day.slice(8, 10)) - 1;

  // A correction counts with the payment it corrects (an advance put right stays an advance).
  const kindOf = new Map<string, Kind>(opts.originals as ReadonlyMap<string, Kind> | undefined);
  for (const r of rows) if (r.id && r.kind) kindOf.set(r.id, r.kind as Kind);
  const effective = (r: ChartPaymentRow): Kind | null => {
    if (r.kind === "correction_plus" || r.kind === "correction_minus") {
      return (r.corrects_payment_id && kindOf.get(r.corrects_payment_id)) || null;
    }
    return (r.kind as Kind | undefined) ?? null;
  };

  const recordedDays = Array.from({ length: dayCount }, () => 0);
  const deliveryDays = Array.from({ length: dayCount }, () => 0);
  const advanceDays = Array.from({ length: dayCount }, () => 0);
  let recordedPrev = 0;
  let tips = 0;
  const deliveryJobs = new Map<string, number>();
  const advanceJobs = new Map<string, number>();
  const addTo = (m: Map<string, number>, job: string | undefined, amount: number) => {
    if (job) m.set(job, (m.get(job) ?? 0) + amount);
  };

  for (const r of rows) {
    if (opts.notMoney?.has(r.payment_mode_id)) continue;
    const day = r.business_date;
    const amount = num(r.signed_amount);
    const kind = effective(r);
    if (kind === "tip") {
      if (day >= monthStart && day <= today) tips += amount;
      continue;
    }
    if (day >= prevStart && day <= prevSameDay) recordedPrev += amount;
    if (day < monthStart || day > today) continue;
    const i = index(day);
    recordedDays[i] = (recordedDays[i] ?? 0) + amount;
    if (kind === "final") {
      deliveryDays[i] = (deliveryDays[i] ?? 0) + amount;
      addTo(deliveryJobs, r.job_id, amount);
    } else if (kind === "advance") {
      advanceDays[i] = (advanceDays[i] ?? 0) + amount;
      addTo(advanceJobs, r.job_id, amount);
    }
  }

  const paid = (m: Map<string, number>) =>
    [...m].filter(([, amount]) => round2(amount) > 0).map(([job]) => job);
  const deliveryPaid = paid(deliveryJobs);
  const advancePaid = paid(advanceJobs);
  const sum = (xs: number[]) => round2(xs.reduce((a, v) => a + v, 0));
  return {
    monthStart,
    today,
    prevStart,
    prevSameDay,
    recorded: sum(recordedDays),
    tips: round2(tips),
    recordedPrev: round2(recordedPrev),
    recordedDays: recordedDays.map(round2),
    delivery: sum(deliveryDays),
    deliveryDays: deliveryDays.map(round2),
    deliveryOrders: deliveryPaid.length,
    paidOrders: new Set([...deliveryPaid, ...advancePaid]).size,
    advance: sum(advanceDays),
    advanceDays: advanceDays.map(round2),
    advanceOrders: advancePaid.length,
    partial: Boolean(opts.partial),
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
