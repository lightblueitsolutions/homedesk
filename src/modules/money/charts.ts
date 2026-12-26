// The two pictures on the money overview (UI part C, DL-2160 to DL-2166): money recorded each day
// (cash-like and other ways, stacked) and how customers paid (one slice per payment mode).
//
// Both are drawn from the shared money figures (public.money_overview_days, DL-5835), the same ones
// the reports and the day-end close read. Refunds and correction lines count against the day and the
// mode they were recorded in. An order put on Pay Later, or paid with points or prepaid balance, brings
// no money that day; it counts when the customer pays (DL-5835). Tips are never part of what came in:
// they stand on their own.

import type { MoneyTiles } from "./tiles";

/** How many days the daily picture shows, ending with the company's today (DL-2161). */
export const CHART_DAYS = 14;
/** Slices with their own colour; every later mode folds into "Other modes" (DL-2163). */
export const NAMED_SLICES = 3;

/** One day and one way of paying, added up by the database. */
export interface ChartRow {
  business_date: string;
  payment_mode_id: string;
  is_cash_like: boolean;
  /** Money that came in, less refunds, corrections included: no Pay Later, points, prepaid balance or tips. */
  money_in: number | string;
  tip_amount: number | string;
}

export interface ChartMode {
  id: string;
  name: string;
  sort_order: number;
  /** The built-in modes' fixed key ("cash", "pay_later"...); null for a company's own mode. */
  base_key?: string | null;
  created_at?: string | null;
  /** Set once the mode is first used; null for a mode never used. Left out in tests = used. */
  first_used_at?: string | null;
}

export interface ChartDay {
  /** YYYY-MM-DD, the company's business day. */
  date: string;
  cash: number;
  other: number;
  total: number;
  /** Not part of the total. */
  tips: number;
}

export interface ChartSlice {
  /** The payment mode, or "other" for the folded slice. */
  key: string;
  /** Mode name; null for the folded slice (the screen names it from the language file). */
  name: string | null;
  amount: number;
  /** Whole-number share of the money shown in the ring, adding up to 100. */
  percent: number;
  /** Colour position 1..4 (4 is always the folded slice). */
  slot: number;
}

export interface MoneyCharts {
  from: string;
  to: string;
  days: ChartDay[];
  slices: ChartSlice[];
  /** Money recorded in the window (refunds and corrections taken off). */
  total: number;
  /** Tips in the window, not part of the total. */
  tips: number;
  /** The number tiles' payment figures (DL-2180); left out by tests of the pictures alone. */
  tiles?: MoneyTiles;
}

/**
 * Modes that settle an order without money coming in (DL-5245). The database counts no money for
 * them; they take no colour of the ring either.
 */
const NOT_MONEY_IN = new Set(["pay_later", "loyalty_points", "prepaid_balance"]);

const round2 = (n: number) => Math.round(n * 100) / 100;
const num = (v: number | string) => {
  const n = typeof v === "string" ? Number(v) : v;
  return Number.isFinite(n) ? n : 0;
};

/** The day `n` days after `day` (YYYY-MM-DD; negative n goes back). */
export function addDays(day: string, n: number): string {
  const d = new Date(`${day}T00:00:00Z`);
  d.setUTCDate(d.getUTCDate() + n);
  return d.toISOString().slice(0, 10);
}

/** The window the pictures cover: CHART_DAYS days ending with `today`. */
export function chartWindow(today: string, days = CHART_DAYS): { from: string; to: string } {
  return { from: addDays(today, -(days - 1)), to: today };
}

/**
 * Whole-number shares that add up to exactly 100 (largest remainder), so the legend never reads
 * 99% or 101%.
 */
export function wholePercents(values: number[]): number[] {
  const total = values.reduce((a, v) => a + v, 0);
  if (total <= 0) return values.map(() => 0);
  const raw = values.map((v) => (v / total) * 100);
  const out = raw.map(Math.floor);
  let left = 100 - out.reduce((a, v) => a + v, 0);
  const order = raw
    .map((v, i) => ({ i, r: v - Math.floor(v) }))
    .sort((a, b) => b.r - a.r || a.i - b.i);
  for (const { i } of order) {
    if (left <= 0) break;
    out[i] = (out[i] ?? 0) + 1;
    left -= 1;
  }
  return out;
}

/** Builds both pictures from the day figures of the window and the company's payment modes. */
export function buildMoneyCharts(
  rows: ChartRow[],
  modes: ChartMode[],
  today: string,
  opts: { days?: number } = {},
): MoneyCharts {
  const { from, to } = chartWindow(today, opts.days ?? CHART_DAYS);
  const count = opts.days ?? CHART_DAYS;
  const days: ChartDay[] = Array.from({ length: count }, (_, i) => ({
    date: addDays(from, i),
    cash: 0,
    other: 0,
    total: 0,
    tips: 0,
  }));
  const byDate = new Map(days.map((d) => [d.date, d]));
  const byMode = new Map<string, number>();

  for (const r of rows) {
    const day = byDate.get(r.business_date);
    if (!day) continue; // outside the window
    const amount = num(r.money_in);
    day.tips += num(r.tip_amount);
    if (r.is_cash_like) day.cash += amount;
    else day.other += amount;
    byMode.set(r.payment_mode_id, (byMode.get(r.payment_mode_id) ?? 0) + amount);
  }
  for (const d of days) {
    d.cash = round2(d.cash);
    d.other = round2(d.other);
    d.total = round2(d.cash + d.other);
    d.tips = round2(d.tips);
  }

  // Colours belong to modes, not to this window's figures (DL-2163): the first three modes in the
  // company's own order (Settings) that have ever been used keep slots 1 to 3 whatever the 14 days
  // hold; every other mode shares slot 4 ("Other modes"). A mode with nothing left after refunds
  // is left out of the ring but keeps its slot.
  const ordered = [...modes].sort(
    (a, b) =>
      a.sort_order - b.sort_order ||
      String(a.created_at ?? "").localeCompare(String(b.created_at ?? "")) ||
      a.name.localeCompare(b.name) ||
      a.id.localeCompare(b.id),
  );
  const slotOf = new Map(
    ordered
      .filter((m) => m.first_used_at !== null && !NOT_MONEY_IN.has(m.base_key ?? ""))
      .slice(0, NAMED_SLICES)
      .map((m, i) => [m.id, i + 1]),
  );
  const names = new Map(modes.map((m) => [m.id, m.name]));
  const positive = [...byMode.entries()]
    .map(([id, amount]) => ({ id, amount: round2(amount) }))
    .filter((m) => m.amount > 0);

  const parts: Array<Omit<ChartSlice, "percent">> = positive
    .filter((m) => slotOf.has(m.id))
    .map((m) => ({
      key: m.id,
      name: names.get(m.id) ?? null,
      amount: m.amount,
      slot: slotOf.get(m.id) ?? NAMED_SLICES + 1,
    }))
    .sort((x, y) => x.slot - y.slot);
  const rest = positive.filter((m) => !slotOf.has(m.id));
  if (rest.length) {
    parts.push({
      key: "other",
      name: null,
      amount: round2(rest.reduce((a, m) => a + m.amount, 0)),
      slot: NAMED_SLICES + 1,
    });
  }
  const percents = wholePercents(parts.map((p) => p.amount));
  const slices = parts.map((p, i) => ({ ...p, percent: percents[i] ?? 0 }));

  return {
    from,
    to,
    days,
    slices,
    total: round2(days.reduce((a, d) => a + d.total, 0)),
    tips: round2(days.reduce((a, d) => a + d.tips, 0)),
  };
}

/** A round top for the daily scale, so the guide lines land on easy numbers. */
export function niceMax(value: number): number {
  if (!(value > 0)) return 1;
  const power = 10 ** Math.floor(Math.log10(value));
  for (const step of [1, 1.5, 2, 2.5, 3, 4, 5, 6, 8, 10]) {
    if (step * power >= value) return step * power;
  }
  return 10 * power;
}
