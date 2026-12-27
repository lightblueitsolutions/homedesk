// One company's (or branch's) formats, ready to use: every date, time, number and amount a person
// reads goes through here, so it follows Settings, Company profile (audit FEAT-01). Framework-free.
// Client screens get it from useFormats() (./RegionalProvider.tsx), server code from
// getFormats() (./server.ts), and both print exactly the same text.
import { t } from "@/core/i18n";
import {
  formatDate,
  formatDateTime,
  formatNumber,
  formatTime,
  MONTHS,
  type RegionalSettings,
} from "./formats";

/** Used only when a company's settings cannot be read. */
export const FALLBACK_REGIONAL: RegionalSettings = {
  countryCode: "IN",
  stateCode: null,
  phoneCountryCode: "+91",
  timeZone: "Asia/Kolkata",
  currencyCode: "INR",
  timeFormat: "12h",
  dateFormat: "D MMM YYYY",
  numberFormat: "indian",
};

/** Signs people know; any other currency shows its code. Fixed, so server and browser always agree. */
const SIGNS: Record<string, string> = { INR: "₹", USD: "$", EUR: "€", GBP: "£", JPY: "¥" };

const WEEKDAYS = ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"];

type Moment = Date | string | number | null | undefined;
type Amount = number | string | null | undefined;

export interface Formats {
  settings: RegionalSettings;
  /** A moment's date in the company's time zone (a calendar day stays that day). Empty for none. */
  date(at: Moment): string;
  /** A moment's time in the company's time zone and clock. */
  time(at: Moment, opts?: { seconds?: boolean }): string;
  dateTime(at: Moment, opts?: { seconds?: boolean }): string;
  /** The same with the name of its time zone, for what is read in several places (standard 3.5). */
  zoned(at: Moment): string;
  /** A calendar day ("2026-11-24"). It has no time zone, so it never moves to the day before. */
  day(day: string | null | undefined): string;
  /** A calendar day with its weekday: "Tue 24/11/2026". */
  weekday(day: string): string;
  /** The name of a calendar day's weekday: "Tuesday". */
  weekdayName(day: string): string;
  /** A time of day with no date ("03:00" or "03:00:00") on the company's clock: "3:00 AM". */
  clock(time: string): string;
  /** A calendar month ("2026-11") as "November 2026", or "Nov 2026" when short. */
  month(month: string, opts?: { short?: boolean }): string;
  /**
   * A length of time, in its two largest parts: "45 min", "3 h 5 min", "13 d 23 h". Opening time is
   * counted in hours only ("36 h"), because a day of it is not 24 hours.
   */
  duration(minutes: number, opts?: { hoursOnly?: boolean }): string;
  /** A whole number, e.g. a count of rows. */
  count(n: Amount): string;
  number(n: Amount, decimals?: number): string;
  /** Points: no decimals when whole, otherwise two. */
  points(n: Amount): string;
  /**
   * An amount in the company's currency, or in the one given. `trim` leaves the decimals out of a
   * whole amount ("₹1,500").
   */
  money(n: Amount, currency?: string, opts?: { trim?: boolean }): string;
}

const toDate = (at: Moment): Date | null => {
  if (at === null || at === undefined || at === "") return null;
  const d = at instanceof Date ? at : new Date(at);
  return Number.isNaN(d.getTime()) ? null : d;
};
const toNumber = (n: Amount): number => {
  const v = typeof n === "string" ? Number(n) : (n ?? 0);
  return Number.isFinite(v) ? v : 0;
};

export function bindFormats(rs: RegionalSettings): Formats {
  const number = (n: Amount, decimals = 2) => formatNumber(toNumber(n), rs, decimals);
  const day = (text: string | null | undefined): string => {
    if (!text) return "";
    const d = /^\d{4}-\d{2}-\d{2}$/.test(text) ? toDate(`${text}T00:00:00Z`) : null;
    return d ? formatDate(d, { ...rs, timeZone: "UTC" }) : text;
  };
  return {
    settings: rs,
    date: (at) => {
      if (typeof at === "string" && /^\d{4}-\d{2}-\d{2}$/.test(at)) return day(at);
      const d = toDate(at);
      return d ? formatDate(d, rs) : "";
    },
    time: (at, opts) => {
      const d = toDate(at);
      return d ? formatTime(d, rs, opts) : "";
    },
    dateTime: (at, opts) => {
      const d = toDate(at);
      return d ? formatDateTime(d, rs, opts) : "";
    },
    zoned: (at) => {
      const d = toDate(at);
      return d ? `${formatDateTime(d, rs)} (${rs.timeZone})` : "";
    },
    day,
    weekday: (text) => {
      const d = toDate(`${text}T00:00:00Z`);
      return d ? `${WEEKDAYS[d.getUTCDay()]!.slice(0, 3)} ${day(text)}` : text;
    },
    weekdayName: (text) => {
      const d = toDate(`${text}T00:00:00Z`);
      return d ? WEEKDAYS[d.getUTCDay()]! : text;
    },
    clock: (text) => {
      const [, h, m] = /^(\d{2}):(\d{2})(?::\d{2})?$/.exec(text) ?? [];
      const d = h ? toDate(`2000-01-01T${h}:${m}:00Z`) : null;
      return d ? formatTime(d, { ...rs, timeZone: "UTC" }) : text;
    },
    month: (month, opts) => {
      const [, y, m] = /^(\d{4})-(\d{2})$/.exec(month) ?? [];
      const name = MONTHS[Number(m) - 1];
      return name ? `${opts?.short ? name.slice(0, 3) : name} ${y}` : month;
    },
    duration: (minutes, opts) => {
      const all = Math.max(0, Math.floor(minutes));
      const d = opts?.hoursOnly ? 0 : Math.floor(all / 1440);
      const [h, m] = [Math.floor(all / 60) - d * 24, all % 60];
      const parts = [
        d ? t("core.time.days", { n: number(d, 0) }) : "",
        h ? t("core.time.hours", { n: h }) : "",
        !d && (m || !h) ? t("core.time.minutes", { n: m }) : "",
      ];
      return parts.filter(Boolean).join(" ");
    },
    count: (n) => number(n, 0),
    number,
    points: (n) => number(n, Number.isInteger(toNumber(n)) ? 0 : 2),
    money: (n, currency = rs.currencyCode, opts) => {
      const v = toNumber(n);
      const whole = opts?.trim && Math.round(v * 100) % 100 === 0;
      const text = formatNumber(Math.abs(v), rs, whole ? 0 : 2);
      const minus = v < 0 && /[1-9]/.test(text) ? "-" : "";
      const sign = SIGNS[currency];
      return `${minus}${sign ?? `${currency} `}${text}`;
    },
  };
}
