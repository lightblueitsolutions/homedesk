// What an amount or a day in a billing file means. The whole column is looked at first, because one
// value alone can be unclear (1,180 or 05/01/2026), and what stays unclear is never guessed: it is
// shown to the person as a line that could not be read.
import type { Cell } from "@/core/files/table";
import { MONTHS, type DateFormat, type NumberFormat } from "@/core/regional/formats";

type Read = (cell: Cell | undefined) => string | null;

// ---------------------------------------------------------------------------------- amounts

const SPACES = /[\s\u00A0\u2007\u2009\u202F\u200B]+/g;
const DOT = /^(\d+|\d{1,3}(,\d{2,3})*,\d{3})?(\.\d+)?$/;
const COMMA = /^(\d+|\d{1,3}(\.\d{2,3})*\.\d{3})?(,\d+)?$/;

interface Parts {
  digits: string;
  minus: boolean;
  side: "cr" | "dr" | null;
}

/** The bare digits and signs of an amount, without the currency, or null when there is other text. */
function amountParts(text: string, currency: string): Parts | null {
  let s = text
    .replace(SPACES, "")
    .replace(/[\u2212\u2013]/g, "-")
    .replace(/[’']/g, "");
  let side: Parts["side"] = null;
  s = s.replace(/(cr|dr)\.?$/i, (m) => {
    side = m[0]!.toLowerCase() === "c" ? "cr" : "dr";
    return "";
  });
  let minus = false;
  if (/^\(.*\)$/.test(s)) {
    minus = true;
    s = s.slice(1, -1);
  }
  const sign = () => {
    if (minus || !/^-|-$/.test(s)) return;
    minus = true;
    s = s.replace(/^-|-$/, "");
  };
  // "1180/-" is a usual way to end an amount in India: no sign.
  s = s.replace(/\/[-=]$/, "");
  sign();
  s = s.replace(new RegExp(`^(\\p{Sc}|${currency}|Rs\\.?)|(\\p{Sc}|${currency})$`, "iu"), "");
  sign();
  return /^[\d.,]*\d$/.test(s) ? { digits: s, minus, side } : null;
}

/** Two decimals, or null when it is larger than any bill can be. */
function money(n: number): string | null {
  if (!Number.isFinite(n) || Math.abs(n) >= 1e12) return null;
  // Half a paisa goes up, also where the computer holds 1.005 as a hair less.
  const cents = Math.round(Math.abs(n) * 100 + 1e-6);
  return `${n < 0 && cents ? "-" : ""}${Math.floor(cents / 100)}.${String(cents % 100).padStart(2, "0")}`;
}

export function amountReader(column: Cell[], format: NumberFormat, currencyCode: string): Read {
  const currency = /^[A-Z]{3}$/.test(currencyCode) ? currencyCode : "INR";
  let onlyDot = 0;
  let onlyComma = 0;
  let marked = 0;
  const sides = new Set<string>();
  for (const c of column) {
    if (c.number !== undefined || c.day || c.noAnswer) continue;
    const p = amountParts(c.text, currency);
    if (!p) continue;
    if (p.side) sides.add(p.side);
    if (/[.,]/.test(p.digits)) marked += 1;
    const dot = DOT.test(p.digits);
    const comma = COMMA.test(p.digits);
    if (dot && !comma) onlyDot += 1;
    if (comma && !dot) onlyComma += 1;
  }
  const own = format === "dot_comma" || format === "space_comma";
  // The file may use the other sign than the company, but one odd line does not turn all others over:
  // at least half of the amounts with a sign in them must be clear about it.
  const other = own ? onlyDot && !onlyComma : onlyComma && !onlyDot;
  const comma = other && (own ? onlyDot : onlyComma) * 2 >= marked ? !own : own;

  return (cell) => {
    if (!cell || cell.day || cell.noAnswer) return null;
    if (cell.number !== undefined) return money(cell.number);
    const p = amountParts(cell.text, currency);
    if (!p || !(comma ? COMMA : DOT).test(p.digits)) return null;
    // Cr and Dr mean the opposite of each other, and which one is a sale depends on the program.
    if (p.side && sides.size > 1) return null;
    const plain = comma
      ? p.digits.replace(/\./g, "").replace(",", ".")
      : p.digits.replace(/,/g, "");
    return money((p.minus ? -1 : 1) * Number(plain));
  };
}

// ------------------------------------------------------------------------------------- days

const MONTH_NAMES = MONTHS.map((m) => m.slice(0, 3).toLowerCase());

function makeDay(y: string, m: number, d: number): string | null {
  const year = y.length === 2 ? 2000 + Number(y) : Number(y);
  if (year < 1990 || year > 2100) return null;
  const at = new Date(Date.UTC(year, m - 1, d));
  if (at.getUTCMonth() !== m - 1 || at.getUTCDate() !== d) return null;
  return at.toISOString().slice(0, 10);
}

const monthOf = (name: string) => MONTH_NAMES.indexOf(name.slice(0, 3).toLowerCase()) + 1;

type Found = { day: string | null } | { first: number; second: number; year: string } | null;

function findDay(raw: string): Found {
  // A time after the day, and the name of the weekday before it, say nothing about the day.
  const s = raw
    .trim()
    .replace(/[T\s]+\d{1,2}:\d{2}.*$/i, "")
    .replace(/^(mon|tue|wed|thu|fri|sat|sun)[a-z]*[,.\s]+/i, "")
    .trim();
  let m = /^(\d{4})[-/. ](\d{1,2})[-/. ](\d{1,2})$/.exec(s) ?? /^(20\d\d)(\d\d)(\d\d)$/.exec(s);
  if (m) return { day: makeDay(m[1]!, Number(m[2]), Number(m[3])) };
  m = /^(\d{1,2})[-/. ](\d{1,2})[-/. ](\d{4}|\d{2})$/.exec(s);
  if (m) return { first: Number(m[1]), second: Number(m[2]), year: m[3]! };
  m = /^(\d{1,2})(?:st|nd|rd|th)?[-/. ]*([a-z]{3,9})\.?[-/,. ]*(\d{4}|\d{2})$/i.exec(s);
  if (m && monthOf(m[2]!)) return { day: makeDay(m[3]!, monthOf(m[2]!), Number(m[1])) };
  m = /^([a-z]{3,9})\.?[-/. ]*(\d{1,2})(?:st|nd|rd|th)?[-/,. ]+(\d{4}|\d{2})$/i.exec(s);
  if (m && monthOf(m[1]!)) return { day: makeDay(m[3]!, monthOf(m[1]!), Number(m[2])) };
  return null;
}

export function dayReader(column: Cell[], format: DateFormat): Read {
  let dayFirst = 0;
  let monthFirst = 0;
  for (const c of column) {
    if (c.number !== undefined || c.day) continue;
    const f = findDay(c.text);
    if (!f || !("first" in f)) continue;
    if (f.first > 12 && f.second <= 12) dayFirst += 1;
    if (f.second > 12 && f.first <= 12) monthFirst += 1;
  }
  const own = format === "MM/DD/YYYY";
  const month = dayFirst && monthFirst ? own : dayFirst ? false : monthFirst ? true : own;

  return (cell) => {
    if (!cell) return null;
    if (cell.day) return cell.day;
    const f = findDay(cell.text);
    if (!f) return null;
    if ("day" in f) return f.day;
    return month ? makeDay(f.year, f.first, f.second) : makeDay(f.year, f.second, f.first);
  };
}
