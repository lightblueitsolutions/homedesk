// What an amount or a day in a billing file means. The whole column is looked at first, because one
// value alone can be unclear (1,180 or 05/01/2026), and what stays unclear is never guessed: it is
// shown to the person as a line that could not be read.
import type { Cell } from "@/core/files/table";
import { MONTHS, type DateFormat, type NumberFormat } from "@/core/regional/formats";

type Read = ((cell: Cell | undefined) => string | null) & {
  /** The file writes them the other way than the company does, and is read its own way. */
  other: boolean;
};

/**
 * Two ways of writing the same thing (1,180.00 or 1.180,00; 25/01 or 01/25). `own` and `other` count the
 * values that can only be the company's way or only the other; `marked` counts all that could show it.
 * `sure` is false when the file speaks against itself: then a value that both ways can read, with
 * another meaning, is not guessed.
 */
function decide(own: number, other: number, marked: number): { other: boolean; sure: boolean } {
  if (!other) return { other: false, sure: true };
  if (!own && other * 2 >= marked) return { other: true, sure: true };
  // An odd line among many clear ones changes nothing.
  return { other: false, sure: own >= other * 10 };
}

// ---------------------------------------------------------------------------------- amounts

const SPACES = /[\s\u00A0\u2007\u2009\u202F\u200B]+/g;
/** Spaces between thousands: 1 234 567,50. */
const SPACED = /^\d{1,3}(?: \d{3})+(?:[.,]\d+)?$/;
const DOT = /^(\d+|\d{1,3}(,\d{2,3})*,\d{3})?(\.\d+)?$/;
const COMMA = /^(\d+|\d{1,3}(\.\d{2,3})*\.\d{3})?(,\d+)?$/;

interface Parts {
  digits: string;
  minus: boolean;
  side: "cr" | "dr" | null;
}

/** The bare digits and signs of an amount, without the currency, or null when there is other text. */
function amountParts(text: string, currency: string, spaced: boolean): Parts | null {
  // A space between two digits parts the thousands, or it is not one number at all.
  const digits = text.replace(SPACES, " ").match(/\d(?:[\d., ]*\d)?/)?.[0] ?? "";
  if (digits.includes(" ") && !(SPACED.test(digits) && (spaced || /[.,]/.test(digits))))
    return null;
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

/** Cr or Dr shown beside an Excel number. */
const sideOf = (beside: string | undefined) =>
  /\b(cr|dr)\b/i.exec(beside ?? "")?.[1]?.toLowerCase();

/** Two decimals, or null when it is larger than any bill can be. */
function money(n: number): string | null {
  if (!Number.isFinite(n) || Math.abs(n) >= 1e12) return null;
  // Half a paisa goes up, also where the computer holds 1.005 as a hair less.
  const cents = Math.round(Math.abs(n) * 100 + 1e-6);
  return `${n < 0 && cents ? "-" : ""}${Math.floor(cents / 100)}.${String(cents % 100).padStart(2, "0")}`;
}

export function amountReader(column: Cell[], format: NumberFormat, currencyCode: string): Read {
  const currency = /^[A-Z]{3}$/.test(currencyCode) ? currencyCode : "INR";
  const spaced = format === "space_comma";
  const own = format === "dot_comma" || spaced;
  let bare = 0;
  let onlyDot = 0;
  let onlyComma = 0;
  let marked = 0;
  let sided = 0;
  let lastIsBare = false;
  const sides = new Set<string>();
  const count = (side: string | null | undefined, empty: boolean) => {
    if (side) {
      sides.add(side);
      sided += 1;
    } else if (!empty) bare += 1;
    if (side || !empty) lastIsBare = !side;
  };
  for (const c of column) {
    if (c.day || c.noAnswer) continue;
    if (c.number !== undefined) {
      count(sideOf(c.beside), c.number === 0);
      continue;
    }
    const p = amountParts(c.text, currency, spaced);
    if (!p) continue;
    count(p.side, !/[1-9]/.test(p.digits));
    if (/[.,]/.test(p.digits)) marked += 1;
    const dot = DOT.test(p.digits);
    const comma = COMMA.test(p.digits);
    if (dot && !comma) onlyDot += 1;
    if (comma && !dot) onlyComma += 1;
  }
  const way = decide(own ? onlyComma : onlyDot, own ? onlyDot : onlyComma, marked);
  const comma = way.other ? !own : own;
  // Cr and Dr mean the opposite of each other, and which one is a sale depends on the program. One of
  // them beside every amount says nothing; beside a few it most likely marks a bill given back. Beside
  // nearly all, or all but the last (the total of the file), it is the amounts without it that are odd.
  const oneSide =
    sides.size === 1 &&
    (bare === 0 || sided >= bare * 10 || (bare === 1 && lastIsBare && sided > 1));
  const odd = (side: string | null | undefined, empty: boolean) =>
    side ? !oneSide : oneSide && !empty;
  // 1.180 is 1,180 in many countries. When no amount in the file shows how it writes them, it is left open.
  const thousand = way.other || (own ? onlyComma : onlyDot) ? null : /^\d{1,3}[.,]\d{3}$/;

  const read = (cell: Cell | undefined) => {
    if (!cell || cell.day || cell.noAnswer) return null;
    if (cell.number !== undefined)
      return odd(sideOf(cell.beside), cell.number === 0) ? null : money(cell.number);
    const p = amountParts(cell.text, currency, spaced);
    if (!p || !(comma ? COMMA : DOT).test(p.digits)) return null;
    if (odd(p.side, !/[1-9]/.test(p.digits))) return null;
    if (p.digits.includes(comma ? "," : ".") && thousand?.test(p.digits)) return null;
    if (!way.sure && /[.,]/.test(p.digits) && DOT.test(p.digits) && COMMA.test(p.digits))
      return null;
    const plain = comma
      ? p.digits.replace(/\./g, "").replace(",", ".")
      : p.digits.replace(/,/g, "");
    return money((p.minus ? -1 : 1) * Number(plain));
  };
  return Object.assign(read, { other: way.other });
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
  const text = raw.trim();
  if (text.length > 60) return null;
  const s = text
    .replace(/(?:T|,?\s+)\d{1,2}[:.]\d{2}(?!\d).*$/i, "")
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

const FIRST_DAY = "1990-01-01";
const LAST_DAY = "2100-12-31";

export function dayReader(
  column: Cell[],
  format: DateFormat,
): Read & {
  /** Excel most likely read the days of this file as months where it could: those are not trusted. */
  turned: boolean;
} {
  const own = format === "MM/DD/YYYY";
  let dayFirst = 0;
  let monthFirst = 0;
  let marked = 0;
  let real = 0;
  let realClear = 0;
  for (const c of column) {
    if (c.day) {
      real += 1;
      if (Number(c.day.slice(8, 10)) > 12) realClear += 1;
    }
    if (c.number !== undefined || c.day) continue;
    const f = findDay(c.text);
    if (!f || !("first" in f)) continue;
    // 07/07 is the same day both ways.
    if (f.first !== f.second) marked += 1;
    if (f.first > 12 && f.second <= 12) dayFirst += 1;
    if (f.second > 12 && f.first <= 12) monthFirst += 1;
  }
  const way = decide(own ? monthFirst : dayFirst, own ? dayFirst : monthFirst, marked);
  const month = way.other ? !own : own;

  // An Excel set to the other order turns 05/01 into a day of the wrong month and leaves 25/01 as text.
  // So: every text is one it could not read, and every real day is one it could have read wrong.
  const turned = real > 0 && !realClear && marked > 0 && marked === dayFirst + monthFirst;

  const read = (cell: Cell | undefined) => {
    if (!cell) return null;
    if (cell.day) return turned || cell.day < FIRST_DAY || cell.day > LAST_DAY ? null : cell.day;
    const f = findDay(cell.text);
    if (!f) return null;
    if ("day" in f) return f.day;
    if (!way.sure && f.first <= 12 && f.second <= 12 && f.first !== f.second) return null;
    return month ? makeDay(f.year, f.first, f.second) : makeDay(f.year, f.second, f.first);
  };
  return Object.assign(read, { other: way.other, turned });
}
