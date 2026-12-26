import { t } from "@/core/i18n";
import { errorCodesFrom } from "@/core/errors/codes";
import { shiftDay } from "@/core/regional/days";
import type { Formats } from "@/core/regional/bound";
import { isUuid } from "@/modules/leads/model";

// Scorecards and the leaderboard (Phase 2 section 9, DL-6320 to DL-6331). The database makes every
// number and leaves out what the reader may not see; here they only get their words. The rules are
// in docs/win-back-and-scorecards.md.

export const PERIODS = ["day", "week", "month"] as const;
export type PeriodKind = (typeof PERIODS)[number];

/** The numbers that open the orders behind them. */
export const MEASURES = [
  "delivery",
  "driver_rating",
  "finished",
  "rating",
  "taken",
  "sent",
  "lead",
  "sale",
] as const;
export type Measure = (typeof MEASURES)[number];

export const BOARDS = ["score", "finished", "taken", "leads"] as const;
export type Board = (typeof BOARDS)[number];

/** Fewer ratings than this give no average, no score and no place. */
export const MIN_RATINGS = 5;
export const ORDERS_PAGE = 50;

export interface Period {
  period: PeriodKind;
  from: string;
  to: string;
  today: string;
}

/** One person at one location. What the reader may not see is not in it at all. */
export interface Card {
  branch_id: string;
  branch_name: string;
  staff_id: string;
  can_open_ratings: boolean;
  /** Own ratings of a time that is not a finished month: the page says when they show. */
  ratings_later?: boolean;
  deliveries: number;
  driver_ratings?: number;
  driver_average?: number | null;
  score?: number | null;
  score_place?: number | null;
  score_of?: number;
  finished: number;
  finished_place: number | null;
  finished_of: number;
  ratings?: number;
  average?: number | null;
  overdue_days?: number;
  taken: number;
  taken_place: number | null;
  taken_of: number;
  sent: number;
  sent_on_time: number;
  leads: number;
  leads_place: number | null;
  leads_of: number;
  sales?: number;
}

export interface Scorecard extends Period {
  staff_id: string;
  name: string;
  is_me: boolean;
  delivery_weight: number;
  overdue_since: string | null;
  cards: Card[];
}

export interface Place {
  id: string;
  name: string;
}

export interface Team extends Period {
  branch_id: string;
  sees_ratings: boolean;
  sees_money: boolean;
  branches: Place[];
  rows: Array<Card & { name: string }>;
}

export interface OrdersBehind {
  total: number;
  shown: number;
  hidden: number;
  rows: Array<{
    id: string;
    number: string;
    at: string;
    late: boolean;
    workspace: string | null;
    stars?: number;
    amount?: number;
  }>;
}

export interface BoardRow {
  place: number;
  name: string;
  value: number;
  is_me: boolean;
}

export interface Leaderboard extends Period {
  branch_id: string;
  branches: Place[];
  boards: Partial<Record<Board, BoardRow[]>>;
}

// ------------------------------------------------------------------------------ the address

export interface Asked {
  period: PeriodKind;
  on?: string;
  who?: string;
  loc?: string;
  what?: Measure;
  page: number;
}

type Query = Record<string, string | string[] | undefined>;

export function askedFrom(q: Query): Asked {
  const out: Asked = {
    period: PERIODS.find((p) => p === q.period) ?? "month",
    page: typeof q.page === "string" && /^[1-9]\d{0,4}$/.test(q.page) ? Number(q.page) : 1,
  };
  if (typeof q.on === "string" && /^\d{4}-\d{2}-\d{2}$/.test(q.on)) out.on = q.on;
  if (isUuid(q.who)) out.who = q.who;
  if (isUuid(q.loc)) out.loc = q.loc;
  const what = MEASURES.find((m) => m === q.what);
  if (what) out.what = what;
  return out;
}

export function hrefFor(path: string, a: Asked): string {
  const q = new URLSearchParams();
  if (a.period !== "month") q.set("period", a.period);
  if (a.on) q.set("on", a.on);
  if (a.who) q.set("who", a.who);
  if (a.loc) q.set("loc", a.loc);
  if (a.what) q.set("what", a.what);
  if (a.page > 1) q.set("page", String(a.page));
  const text = q.toString();
  return text ? `${path}?${text}` : path;
}

/** The same question for the database. */
export const argsFrom = (a: Asked) => ({
  period: a.period,
  on: a.on ?? null,
  staff_id: a.who ?? null,
  branch_id: a.loc ?? null,
  measure: a.what ?? null,
  offset: (a.page - 1) * ORDERS_PAGE,
});

// --------------------------------------------------------------------------------- the time

export function periodName(p: Period, f: Formats): string {
  if (p.period === "day") return f.weekday(p.from);
  if (p.period === "month") return f.month(p.from.slice(0, 7));
  return t("scorecards.period.range", { from: f.day(p.from), to: f.day(p.to) });
}

/** A day in the time before (-1) or after (1), or null when that has not begun. */
export function stepped(p: Period, by: -1 | 1): string | null {
  // The day before the first day is in the time before; a month is named by its first day.
  const next = by === 1 ? shiftDay(p.to, 1) : shiftDay(p.from, -1);
  if (next > p.today) return null;
  if (p.period === "month") return `${next.slice(0, 7)}-01`;
  return p.period === "week" && by === -1 ? shiftDay(p.from, -7) : next;
}

// ------------------------------------------------------------------------------ the numbers

export interface CardNumber {
  key: string;
  label: string;
  value: string;
  /** One line: how the number is made. */
  how: string;
  /** What stands beside the value, such as how many ratings it is made from. */
  note?: string;
  place?: string;
  /** Too few ratings: words stand where the number would be. */
  missing?: boolean;
  /** The orders behind it, when the reader may open them. */
  what?: Measure;
}

export interface CardGroup {
  key: "driving" | "work" | "desk";
  numbers: CardNumber[];
}

export function groupsOf(
  c: Card,
  f: Formats,
  facts: { weight: number; since: string | null },
): CardGroup[] {
  const make = (
    key: string,
    value: string,
    more: Partial<CardNumber> & { vars?: Record<string, string>; howKey?: string } = {},
  ): CardNumber => {
    const { vars, howKey, ...rest } = more;
    return {
      key,
      label: t(`scorecards.numbers.${key}`),
      value,
      how: t(`scorecards.how.${howKey ?? key}`, vars),
      ...rest,
    };
  };
  const count = (key: string, n: number, what: Measure, place?: number | null, of?: number) =>
    make(key, f.count(n), {
      ...(n > 0 ? { what } : {}),
      ...(place ? { place: t("scorecards.place", { place, of: of ?? place }) } : {}),
    });
  const later = (key: string, vars?: Record<string, string>) =>
    make(key, t("scorecards.later"), {
      note: t("scorecards.laterNote"),
      missing: true,
      ...(vars ? { vars } : {}),
    });
  const average = (key: string, n: number, value: number | null | undefined, what: Measure) => {
    if (c.ratings_later) return later(key);
    const open = n > 0 && c.can_open_ratings ? { what } : {};
    return typeof value === "number"
      ? make(key, f.number(value, 1), {
          // Who may not see single ratings is not told how many there are: the database says 5.
          note: t(c.can_open_ratings ? "scorecards.ratingsFrom" : "scorecards.ratingsFromMin", {
            n: f.count(n),
          }),
          ...open,
        })
      : make(key, t("scorecards.notEnough"), {
          note: t("scorecards.ratingsCount", { n, min: MIN_RATINGS }),
          missing: true,
          ...open,
        });
  };

  const groups: CardGroup[] = [];
  if (c.deliveries > 0 || (c.driver_ratings ?? 0) > 0) {
    const numbers = [count("deliveries", c.deliveries, "delivery")];
    if (c.driver_ratings !== undefined) {
      const vars = { deliveries: String(facts.weight), rating: String(100 - facts.weight) };
      numbers.push(
        average("driver_average", c.driver_ratings, c.driver_average, "driver_rating"),
        c.ratings_later
          ? later("score", vars)
          : make(
              "score",
              typeof c.score === "number"
                ? f.count(c.score)
                : t(
                    c.deliveries === 0 && (c.driver_ratings ?? 0) >= MIN_RATINGS
                      ? "scorecards.noDeliveries"
                      : "scorecards.notEnough",
                  ),
              {
                vars,
                ...(typeof c.score === "number" ? {} : { missing: true }),
                ...(c.score_place
                  ? { place: t("scorecards.place", { place: c.score_place, of: c.score_of ?? 1 }) }
                  : {}),
              },
            ),
      );
    }
    groups.push({ key: "driving", numbers });
  }
  if (c.finished > 0 || (c.ratings ?? 0) > 0 || (c.overdue_days ?? 0) > 0) {
    const numbers = [
      count("finished", c.finished, "finished", c.finished_place, c.finished_of),
      ...(c.ratings !== undefined ? [average("average", c.ratings, c.average, "rating")] : []),
      ...(c.overdue_days !== undefined
        ? [
            make("overdue_days", f.count(c.overdue_days), {
              ...(facts.since
                ? { vars: { since: f.day(facts.since) } }
                : { howKey: "overdue_days_none" }),
            }),
          ]
        : []),
    ];
    groups.push({ key: "work", numbers });
  }
  if (c.taken > 0 || c.sent > 0 || c.leads > 0 || (c.sales ?? 0) !== 0) {
    const numbers = [count("taken", c.taken, "taken", c.taken_place, c.taken_of)];
    if (c.sent > 0)
      numbers.push(
        make(
          "sent_on_time",
          t("scorecards.outOf", { n: f.count(c.sent_on_time), of: f.count(c.sent) }),
          { what: "sent" },
        ),
      );
    numbers.push(count("leads", c.leads, "lead", c.leads_place, c.leads_of));
    if (c.sales !== undefined)
      numbers.push(make("sales", f.money(c.sales), c.sales !== 0 ? { what: "sale" } : {}));
    groups.push({ key: "desk", numbers });
  }
  return groups;
}

// ----------------------------------------------------------------------------- the settings

export interface ScorecardSettings {
  deliveryWeight: number;
  leaderboard: boolean;
}

export const SCORECARD_ERRORS = [
  "not_signed_in",
  "not_allowed",
  "value_invalid",
  "weight_invalid",
  "failed",
] as const;
export type ScorecardError = (typeof SCORECARD_ERRORS)[number];
export type ScorecardResult = { ok: true } | { ok: false; errors: ScorecardError[] };
const KNOWN = new Set<string>(SCORECARD_ERRORS);

export const scorecardErrors = (
  e: { hint?: string | null; code?: string | null } | null,
): ScorecardError[] =>
  errorCodesFrom<ScorecardError>(e, KNOWN, { "42501": "not_allowed", "22023": "value_invalid" });

export const isWeight = (n: unknown): n is number =>
  typeof n === "number" && Number.isInteger(n) && n >= 0 && n <= 100;
