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
}

export function linesToSend(
  rows: Line[],
  header: number,
  columns: Columns,
  settings: Pick<RegionalSettings, "numberFormat" | "dateFormat" | "currencyCode">,
): SentLines {
  const data = rows.slice(header + 1);
  const column = (i: number) => data.flatMap((r) => (i >= 0 && r.cells[i] ? [r.cells[i]] : []));
  const amount = amountReader(column(columns.amount), settings.numberFormat, settings.currencyCode);
  const day = dayReader(column(columns.date), settings.dateFormat);
  const out: SentLines = { lines: [], empty: 0, unread: { amount: 0, date: 0 }, tooMany: null };
  const filled = (r: Line, i: number) => {
    const c = i >= 0 ? r.cells[i] : undefined;
    return c !== undefined && (c.text.trim() !== "" || c.noAnswer === true);
  };
  for (const r of data) {
    if (![columns.number, columns.amount, columns.date].some((i) => filled(r, i))) {
      out.empty += 1;
      continue;
    }
    const a = amount(r.cells[columns.amount]);
    const d = columns.date >= 0 ? (day(r.cells[columns.date]) ?? "") : null;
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
  else if (new TextEncoder().encode(JSON.stringify(out.lines)).length > MAX_SEND_BYTES)
    out.tooMany = "size";
  return out;
}
