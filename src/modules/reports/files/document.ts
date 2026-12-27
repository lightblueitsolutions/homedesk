import type { Formats } from "@/core/regional/bound";

// What a downloaded report holds, before it becomes a PDF, an Excel file or a CSV file (DL-5840). The
// three writers read the same document, so they always hold the same rows, columns and totals.

export const VALUE_TYPES = [
  "text",
  "int",
  "heat",
  "decimal",
  "money",
  "percent",
  "date",
  "datetime",
  "month",
  "duration",
] as const;
/** How a value is written. Names, orders, phones and chosen words arrive here as text. */
export type ValueType = (typeof VALUE_TYPES)[number];

export type Cell = string | number | null;

export interface FileColumn {
  label: string;
  type: ValueType;
}

export interface FileSection {
  /** Named when the file holds more than one table. */
  heading?: string;
  columns: FileColumn[];
  /** Rows in pieces, read one piece at a time: a large report never sits in memory. */
  rows: AsyncIterable<Cell[][]> | Iterable<Cell[][]>;
  /** One value per column, or null for none. */
  totals: Cell[] | null;
  count: number;
  /** Said under the table in place of the number of rows; empty for nothing. */
  foot?: string;
}

/** The line under a table. */
export const footOf = (s: FileSection, words: FileDocument["words"]): string =>
  s.count === 0 ? words.empty : (s.foot ?? words.rows(s.count));

export interface FileDocument {
  company: string;
  title: string;
  /** The period, the filters and who asked, one line each. */
  lines: string[];
  /** What the report counts. */
  note: string;
  sections: FileSection[];
  words: {
    total: string;
    /** "1,234 rows" */
    rows: (count: number) => string;
    /** "Page 3 of", followed by the number of pages. */
    pageOf: (page: number) => string;
    empty: string;
    hour: string;
    minute: string;
  };
}

/** Where a writer sends its bytes. Resolves when the bytes are taken, so a writer never runs ahead. */
export type Sink = (bytes: Uint8Array) => Promise<void> | void;

export const isNumeric = (t: ValueType): boolean =>
  t === "int" ||
  t === "heat" ||
  t === "decimal" ||
  t === "money" ||
  t === "percent" ||
  t === "duration";

export const toNumber = (v: Cell): number | null => {
  if (v === null || v === "") return null;
  const n = typeof v === "number" ? v : Number(v);
  return Number.isFinite(n) ? n : null;
};

/** "3 h 05 min", or "12 min". */
export function durationText(seconds: number, w: { hour: string; minute: string }): string {
  const all = Math.round(Math.abs(seconds) / 60);
  const h = Math.floor(all / 60);
  const m = all % 60;
  const text = h ? `${h} ${w.hour} ${String(m).padStart(2, "0")} ${w.minute}` : `${m} ${w.minute}`;
  return seconds < 0 && all > 0 ? `-${text}` : text;
}

/** A value as a person reads it, in the company's own formats: the screen and the PDF. */
export function cellText(
  v: Cell,
  type: ValueType,
  f: Formats,
  w: { hour: string; minute: string },
): string {
  if (v === null || v === "") return "";
  switch (type) {
    case "int":
    case "heat":
      return f.count(v);
    case "decimal":
      return f.points(v);
    case "money":
      return f.money(v);
    case "percent":
      return `${f.number(v, 1)}%`;
    case "date":
      return f.day(String(v));
    case "datetime":
      return f.dateTime(v);
    case "month":
      return f.month(String(v), { short: true });
    case "duration":
      return durationText(toNumber(v) ?? 0, w);
    default:
      return String(v);
  }
}
