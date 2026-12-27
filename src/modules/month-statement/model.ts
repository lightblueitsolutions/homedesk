import { t } from "@/core/i18n";
import { shiftDay } from "@/core/regional/days";
import { reportHref, type ReportFilters } from "@/modules/reports/model";

// The month-end statement: what public.report_month_statement answers, and its lines. The page and
// the file print the same lines, so they always agree (DL-6020 to DL-6023).

export interface MonthStatement {
  from: string;
  to: string;
  today: string;
  is_over: boolean;
  branch_id: string | null;
  type_label: string | null;
  branches: { id: string; name: string; type_label: string }[];
  can_export: boolean;
  can_compare: boolean;
  is_left_shown: boolean;
  /** Days with money that nobody closed, by location; today is not one of them. */
  open_days: { branch_id: string; name: string; days: string[] }[];
  billed: {
    written: number;
    corrections: number;
    /** Part of the bills, on orders cancelled by now. */
    cancelled: number;
    delivery_fees: number;
    surcharges: number;
    total: number;
    workspaces: { name: string; written: number; corrections: number; total: number }[];
  };
  /** Already taken off the bills, or paid with points: named, never taken off again. */
  discounts: { points: number; vouchers: number };
  received: {
    modes: { name: string; total: number; is_money: boolean }[];
    refunds: number;
    corrections: number;
    /** Memberships and prepaid balance that were sold: received without a bill. */
    sold: number;
    total: number;
    money_in: number;
  };
  tips: number;
  cash: { received: number; handed_over: number; difference: number };
  /** Null for a person who may not see Pay Later. */
  pay_later: {
    charged: number;
    paid_back: number;
    written_off: number;
    other: number;
    change: number;
  } | null;
  /** As it stands now, whatever month is shown. */
  owed: { orders: number; pay_later: number | null };
  /** Null for a person who may not see staff pay at every location shown. */
  incentives: { earned: number; settled: number; promoters: number } | null;
  driver_pay: { pay: number; tips: number; settled: number } | null;
  left: { why: "hidden" | "staff_pay" | null; amount: number | null };
}

export const parseStatement = (raw: unknown): MonthStatement | null =>
  raw && typeof raw === "object" && "billed" in raw && "received" in raw
    ? (raw as MonthStatement)
    : null;

export interface StatementLine {
  key: string;
  label: string;
  amount: number;
  /** The report this line comes from. */
  href?: string;
  /** A sum of the lines above it. */
  strong?: boolean;
}
export interface StatementSection {
  key: string;
  title: string;
  note?: string;
  lines: StatementLine[];
}

const k = "monthStatement";

/** Every line of the statement in the order it is read. A line that is 0 and explains nothing is left out. */
export function statementSections(s: MonthStatement): StatementSection[] {
  const place: ReportFilters = s.branch_id
    ? { branch_id: s.branch_id }
    : s.type_label
      ? { type_label: s.type_label }
      : {};
  const report = (key: string) => reportHref(key, { from: s.from, to: s.to, ...place });
  const line = (
    section: string,
    key: string,
    amount: number,
    more: Partial<StatementLine> = {},
  ): StatementLine => ({
    key: `${section}.${key}`,
    label: t(`${k}.${section}.${key}`),
    amount,
    ...more,
  });
  const some = (l: StatementLine): StatementLine[] => (l.amount === 0 ? [] : [l]);

  const b = s.billed;
  const r = s.received;
  const extras = [
    ...some(line("billed", "delivery_fees", b.delivery_fees)),
    ...some(line("billed", "surcharges", b.surcharges)),
  ];
  const sections: StatementSection[] = [
    {
      key: "billed",
      title: t(`${k}.billed.title`),
      note: b.cancelled ? t(`${k}.billed.cancelledNote`) : undefined,
      lines: [
        ...b.workspaces.map((w, i) => ({
          key: `billed.w${i}`,
          label: w.name,
          amount: w.written,
        })),
        line("billed", "corrections", b.corrections, { href: report("refunds_corrections") }),
        ...some(line("billed", "cancelled", b.cancelled)),
        line("billed", "bills", b.written + b.corrections, {
          strong: true,
          href: report("day_end"),
        }),
        ...extras,
        ...(extras.length ? [line("billed", "total", b.total, { strong: true })] : []),
      ],
    },
    {
      key: "discounts",
      title: t(`${k}.discounts.title`),
      note: t(`${k}.discounts.note`),
      lines: [
        line("discounts", "vouchers", s.discounts.vouchers),
        line("discounts", "points", s.discounts.points),
      ],
    },
    {
      key: "received",
      title: t(`${k}.received.title`),
      note: t(`${k}.received.note`),
      lines: [
        ...r.modes.map((m, i) => ({
          key: `received.m${i}`,
          label: m.name,
          amount: m.total,
          href: report("collections"),
        })),
        ...some(line("received", "refunds", r.refunds, { href: report("refunds_corrections") })),
        ...some(
          line("received", "corrections", r.corrections, { href: report("refunds_corrections") }),
        ),
        ...some(line("received", "sold", r.sold)),
        line("received", "total", r.total, { strong: true, href: report("collections") }),
        line("received", "money_in", r.money_in, { strong: true, href: report("collections") }),
      ],
    },
    {
      key: "cash",
      title: t(`${k}.cash.title`),
      lines: [
        line("cash", "received", s.cash.received, { href: report("day_end") }),
        line("cash", "tips", s.tips),
        line("cash", "handed_over", s.cash.handed_over, { href: report("cash_handover_list") }),
        line("cash", "difference", s.cash.difference, { href: report("day_end") }),
      ],
    },
  ];
  if (s.pay_later)
    sections.push({
      key: "pay_later",
      title: t(`${k}.pay_later.title`),
      lines: [
        line("pay_later", "charged", s.pay_later.charged),
        line("pay_later", "paid_back", -s.pay_later.paid_back),
        line("pay_later", "written_off", -s.pay_later.written_off),
        ...some(line("pay_later", "other", s.pay_later.other)),
        line("pay_later", "change", s.pay_later.change, { strong: true }),
      ],
    });
  sections.push({
    key: "owed",
    title: t(`${k}.owed.title`),
    note: t(`${k}.owed.note`),
    lines: [
      line("owed", "orders", s.owed.orders),
      ...(s.owed.pay_later === null ? [] : [line("owed", "pay_later", s.owed.pay_later)]),
    ],
  });
  if (s.incentives || s.driver_pay)
    sections.push({
      key: "staff",
      title: t(`${k}.staff.title`),
      note: t(`${k}.staff.note`),
      lines: [
        ...(s.incentives
          ? [
              line("staff", "incentives", s.incentives.earned, { href: report("incentives") }),
              ...some(line("staff", "promoters", s.incentives.promoters)),
            ]
          : []),
        ...(s.driver_pay
          ? [
              line("staff", "driver_pay", s.driver_pay.pay),
              line("staff", "driver_tips", s.driver_pay.tips),
              line("staff", "driver_total", s.driver_pay.pay + s.driver_pay.tips, {
                href: report("driver_payouts"),
              }),
            ]
          : []),
      ],
    });
  if (s.left.amount !== null && s.incentives && s.driver_pay)
    sections.push({
      key: "left",
      title: t(`${k}.left.title`),
      note: t(`${k}.left.note`),
      lines: [
        line("left", "money_in", r.money_in),
        line("left", "incentives", -(s.incentives.earned + s.incentives.promoters)),
        line("left", "driver_pay", -s.driver_pay.pay),
        line("left", "amount", s.left.amount, { strong: true }),
      ],
    });
  return sections;
}

// ---------------------------------------------------------------- which month

const lastDay = (month: string): string => {
  const [y, m] = month.split("-").map(Number) as [number, number];
  return new Date(Date.UTC(y, m, 0)).toISOString().slice(0, 10);
};
export const monthBefore = (month: string): string => shiftDay(`${month}-01`, -1).slice(0, 7);

/** This month and the 24 before it, newest first. */
export function monthsToChoose(today: string): string[] {
  const out = [today.slice(0, 7)];
  while (out.length < 25) out.push(monthBefore(out[out.length - 1]!));
  return out;
}

/** The month in the address, or the last one that is over: that is the one people close. */
export function monthFromQuery(v: string | string[] | undefined, today: string): string {
  const now = today.slice(0, 7);
  return typeof v === "string" && /^\d{4}-(0[1-9]|1[0-2])$/.test(v) && v <= now && v >= "2000-01"
    ? v
    : monthBefore(now);
}

/** The days of a month; the running month goes up to today. */
export const daysOf = (month: string, today: string): { from: string; to: string } => {
  const to = lastDay(month);
  return { from: `${month}-01`, to: to > today ? today : to };
};

export const STATEMENT_ERRORS = [
  "not_signed_in",
  "not_allowed",
  "value_invalid",
  "failed",
] as const;
export type StatementError = (typeof STATEMENT_ERRORS)[number];
export type SaveAnswer = { ok: true } | { ok: false; error: StatementError };
