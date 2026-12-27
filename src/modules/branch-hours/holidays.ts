import { parseCsv } from "@/modules/customers/lib/csv";
import type { DateFormat } from "@/core/regional/formats";
import { isIsoDate, type BranchHoursErrorKey, type Holiday } from "./model";

// Holidays of the whole company and of a location (standard 8.11, DL-5868): the pure rules the
// screens use. The database has the same rule for a holiday in app.is_holiday.

/** A holiday as it is stored: a yearly one stands once. */
export interface HolidayRow extends Holiday {
  /** The last day a yearly holiday counts; null while it goes on. */
  endsOn: string | null;
}

/** A holiday somebody is about to add. */
export interface HolidayDraft {
  /** YYYY-MM-DD, or empty. */
  on: string;
  name: string;
  isYearly: boolean;
}

/** Every holiday from one day to another, a yearly one in each of its years, in order. */
export function holidaysBetween(list: HolidayRow[], from: string, to: string): Holiday[] {
  const out: Holiday[] = [];
  for (const { endsOn, ...h } of list) {
    const first = h.isYearly ? Math.max(Number(h.on.slice(0, 4)), Number(from.slice(0, 4))) : 0;
    const last = h.isYearly ? Number(to.slice(0, 4)) : 0;
    for (let year = first; year <= last; year += 1) {
      const on = h.isYearly ? `${year}${h.on.slice(4)}` : h.on;
      if (isIsoDate(on) && on >= from && on <= to && on >= h.on && (!endsOn || on <= endsOn))
        out.push({ ...h, on });
    }
  }
  return out.sort((a, b) => a.on.localeCompare(b.on) || a.name.localeCompare(b.name, "en"));
}

/** The company's single days of the year before, on the same dates of `year`, for a last look. */
export function repeatInYear(
  list: HolidayRow[],
  year: number,
  today: string,
  taken: ReadonlySet<string>,
): HolidayDraft[] {
  return holidaysBetween(
    list.filter((h) => !h.isYearly && h.branchId === null),
    `${year - 1}-01-01`,
    `${year - 1}-12-31`,
  )
    .map((h) => ({ on: `${year}${h.on.slice(4)}`, name: h.name, isYearly: false }))
    .filter((h) => isIsoDate(h.on) && h.on >= today && !taken.has(h.on));
}

/** What is wrong with each row somebody is about to add, or null. */
export function draftProblems(
  drafts: HolidayDraft[],
  limits: { today: string; last: string; taken: ReadonlySet<string> },
): Array<BranchHoursErrorKey | null> {
  const seen = new Set<string>();
  const yearly: string[] = [];
  const comesBack = (on: string) => yearly.some((y) => y < on && y.slice(5) === on.slice(5));
  return drafts.map((d) => {
    if (!isIsoDate(d.on)) return "date_invalid";
    if (!d.name.trim() || d.name.trim().length > 80) return "holiday_name_invalid";
    if (d.on < limits.today || d.on > limits.last) return "date_out_of_range";
    if (seen.has(d.on) || limits.taken.has(d.on) || comesBack(d.on)) return "holiday_exists";
    seen.add(d.on);
    if (d.isYearly) yearly.push(d.on);
    return null;
  });
}

const YES = new Set(["yes", "y", "true", "1", "on"]);
const PLAIN = /^(\d{1,4})[/.\- ](\d{1,2})[/.\- ](\d{1,4})$/;

const NAMED = /^(\d{1,2})[/.\- ]([a-z]{3,9})\.?[/.\- ](\d{4})$/i;
const MONTHS =
  "january february march april may june july august september october november december".split(
    " ",
  );

/** A date as 2027-01-26, 26 Jan 2027 or in the company's own order; anything else is null, never a guess. */
function readDate(text: string, dateFormat: DateFormat): string | null {
  const named = NAMED.exec(text.trim());
  if (named) {
    const month = MONTHS.findIndex((m) => m.startsWith(named[2]!.toLowerCase())) + 1;
    const iso = `${named[3]}-${String(month).padStart(2, "0")}-${named[1]!.padStart(2, "0")}`;
    return isIsoDate(iso) ? iso : null;
  }
  const m = PLAIN.exec(text.trim());
  if (!m) return null;
  const [a, b, c] = [m[1]!, m[2]!, m[3]!];
  if (a.length !== 4 && dateFormat === "YYYY-MM-DD") return null;
  const [year, month, day] =
    a.length === 4 ? [a, b, c] : dateFormat === "MM/DD/YYYY" ? [c, a, b] : [c, b, a];
  const iso = `${year}-${month.padStart(2, "0")}-${day.padStart(2, "0")}`;
  return isIsoDate(iso) ? iso : null;
}

const isFirstWithSemicolons = (text: string) => /^[^,\r\n]*;/.test(text.trimStart());
/** Trades the two signs, so that the one reader of CSV does the rest, and trades them back. */
const bySemicolon = (line: string) => {
  const trade = (s: string) => s.replace(/[;,]/g, (c) => (c === ";" ? "," : ";"));
  return (parseCsv(trade(line))[0] ?? []).map(trade);
};

/** The most that one save takes, as in the database. */
export const MAX_HOLIDAYS_AT_ONCE = 100;

/** A CSV file with date, name and "every year". `wrong` names the lines that cannot be read. */
export function readHolidayFile(
  text: string,
  dateFormat: DateFormat,
): { rows: HolidayDraft[]; wrong: number[] } {
  // Line by line, so that `wrong` has the numbers of the file with its empty lines. Many spreadsheets
  // write semicolons; then a comma belongs to a name.
  const lines = text
    .split(/\r\n|\r|\n/)
    .map((line) => (isFirstWithSemicolons(text) ? bySemicolon(line) : (parseCsv(line)[0] ?? [])));
  const first = lines.findIndex((cells) => cells.length > 0);
  const rows: HolidayDraft[] = [];
  const wrong: number[] = [];
  lines.forEach((cells, i) => {
    if (!cells.length || (i === first && !/\d/.test(cells[0] ?? ""))) return;
    const on = readDate(cells[0] ?? "", dateFormat);
    const name = (cells[1] ?? "").trim();
    if (!on || !name || name.length > 80) wrong.push(i + 1);
    else rows.push({ on, name, isYearly: YES.has((cells[2] ?? "").trim().toLowerCase()) });
  });
  return { rows, wrong };
}
