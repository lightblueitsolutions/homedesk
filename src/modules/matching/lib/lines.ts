// The lines of a billing file as they are sent: the line number, the bill number as typed, and a
// clean amount and day. Nothing else of the file leaves the browser, and the file is not kept.
import type { Line } from "@/core/files/table";
import type { RegionalSettings } from "@/core/regional/formats";
import type { Columns } from "./columns";
import { amountReader, dayReader } from "./read-values";

export const MAX_LINES = 20_000;
/** One request to the server may be 1 MB; the rest of the request needs a little of it. */
export const MAX_SEND_BYTES = 900 * 1024;
export const MAX_FILE_MB = 10;

/** [line in the file, bill number, amount ("" when not readable), day (null without a date column)] */
export type SentLine = [number, string, string, string | null];

export interface SentLines {
  lines: SentLine[];
  /** Lines where none of the chosen columns holds anything: left out. */
  empty: number;
  /** Lines whose amount or day could not be read: sent, and shown in the result. */
  unread: { amount: number; date: number };
  tooMany: "lines" | "size" | null;
  /** The file writes these the other way than the company, and is read its own way. */
  otherWay: { amount: boolean; date: boolean };
  /** CSV: lines with more cells than the file has columns, so an amount may stand in another column. */
  moved: number;
  /** The days Excel most likely turned round, 5 January into 1 May. */
  turned: boolean;
}

/** How many columns a CSV has: as many as the line of names, or as most lines have. */
function widthOf(rows: Line[], header: number): number {
  if (header >= 0) return rows[header]?.cells.length ?? 0;
  const often = new Map<number, number>();
  for (const r of rows) often.set(r.cells.length, (often.get(r.cells.length) ?? 0) + 1);
  return [...often].reduce((best, w) => (w[1] > best[1] ? w : best), [0, 0])[0];
}

/** The lines on their way to the server: days as a count from the first one, to fit in one request. */
export interface PackedLines {
  first: string;
  /** The last part: days after `first`, -1 for a day that could not be read, null for no date column. */
  lines: Array<[number, string, string, number | null]>;
}

const DAY = 86_400_000;

export function packLines(lines: SentLine[]): PackedLines {
  const first = lines.reduce((f, [, , , d]) => (d && (!f || d < f) ? d : f), "") || "2000-01-01";
  const start = Date.parse(first);
  const count = (d: string | null) =>
    d === null ? null : d === "" ? -1 : Math.round((Date.parse(d) - start) / DAY);
  return { first, lines: lines.map(([line, no, amount, d]) => [line, no, amount, count(d)]) };
}

/** The same lines again, or null when this is not what the page sends. */
export function unpackLines(packed: unknown): SentLine[] | null {
  const p = packed as Partial<PackedLines> | null;
  if (!p || typeof p !== "object" || !Array.isArray(p.lines)) return null;
  const start =
    typeof p.first === "string" && /^\d{4}-\d\d-\d\d$/.test(p.first) ? Date.parse(p.first) : NaN;
  if (Number.isNaN(start)) return null;
  const out: SentLine[] = [];
  for (const l of p.lines as unknown[]) {
    if (!Array.isArray(l) || l.length !== 4) return null;
    const [line, no, amount, n] = l as [unknown, unknown, unknown, unknown];
    if (typeof line !== "number" || typeof no !== "string" || typeof amount !== "string")
      return null;
    if (n === null) out.push([line, no, amount, null]);
    else if (n === -1) out.push([line, no, amount, ""]);
    else if (typeof n === "number" && Number.isInteger(n) && n >= 0 && n < 100_000)
      out.push([line, no, amount, new Date(start + n * DAY).toISOString().slice(0, 10)]);
    else return null;
  }
  return out;
}

export function linesToSend(
  rows: Line[],
  header: number,
  columns: Columns,
  settings: Pick<RegionalSettings, "numberFormat" | "dateFormat" | "currencyCode">,
  csv = false,
): SentLines {
  const data = rows.slice(header + 1);
  const width = csv ? widthOf(rows, header) : Infinity;
  const hasMoved = (r: Line) => r.cells.slice(width).some((c) => c.text.trim() !== "");
  const column = (i: number) =>
    data.flatMap((r) => (i >= 0 && r.cells[i] && !hasMoved(r) ? [r.cells[i]] : []));
  const amount = amountReader(column(columns.amount), settings.numberFormat, settings.currencyCode);
  const day = dayReader(column(columns.date), settings.dateFormat);
  const out: SentLines = {
    lines: [],
    empty: 0,
    unread: { amount: 0, date: 0 },
    tooMany: null,
    otherWay: { amount: amount.other, date: day.other },
    moved: 0,
    turned: day.turned,
  };
  const filled = (r: Line, i: number) => {
    const c = i >= 0 ? r.cells[i] : undefined;
    return c !== undefined && (c.text.trim() !== "" || c.noAnswer === true);
  };
  for (const r of data) {
    if (![columns.number, columns.amount, columns.date].some((i) => filled(r, i))) {
      out.empty += 1;
      continue;
    }
    const moved = hasMoved(r);
    if (moved) out.moved += 1;
    const a = moved ? null : amount(r.cells[columns.amount]);
    const d = columns.date >= 0 ? ((moved ? null : day(r.cells[columns.date])) ?? "") : null;
    if (a === null) out.unread.amount += 1;
    if (d === "") out.unread.date += 1;
    // The database cannot hold a zero letter; the next one is refused there as unreadable, as it should.
    const number = (r.cells[columns.number]?.text ?? "")
      .trim()
      .replace(/\0/g, "\u0001")
      .slice(0, 200);
    out.lines.push([r.line, number, a ?? "", d]);
  }
  if (out.lines.length > MAX_LINES) out.tooMany = "lines";
  else if (new TextEncoder().encode(JSON.stringify(packLines(out.lines))).length > MAX_SEND_BYTES)
    out.tooMany = "size";
  return out;
}
