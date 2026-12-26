// Which line of a billing file holds the column names, and which column is which. The columns chosen
// last time come first; then the usual names; and what is not known is left for the person.
import type { Line } from "@/core/files/table";

/** The columns as they are remembered: their names in the file. */
export interface ColumnMap {
  number: string;
  amount: string;
  date?: string | null;
}
/** The columns as they are chosen: their place in the line, -1 for none. */
export interface Columns {
  number: number;
  amount: number;
  date: number;
}
export interface ColumnLabel {
  /** The name that is shown and remembered; each column has its own. */
  value: string;
  /** The name in the file, or null. */
  name: string | null;
  letter: string;
}

const clean = (s: string) =>
  s
    .toLowerCase()
    .replace(/[^\p{L}\p{N}]+/gu, " ")
    .trim();

// Best first: a file often has several amounts, and the one the customer pays is the net one.
const USUAL = {
  number: [
    "bill no",
    "bill number",
    "bill num",
    "billno",
    "invoice no",
    "invoice number",
    "invoice num",
    "invoiceno",
    "inv no",
    "inv number",
    "invoice",
    "bill",
    "voucher no",
    "voucher number",
    "vch no",
    "receipt no",
    "receipt number",
    "document no",
    "document number",
    "doc no",
    "ref no",
    "number",
  ],
  amount: [
    "net amount",
    "net amt",
    "net total",
    "net payable",
    "net",
    "bill amount",
    "bill amt",
    "invoice amount",
    "invoice value",
    "invoice total",
    "bill total",
    "bill value",
    "grand total",
    "total amount",
    "total amt",
    "total value",
    "amount payable",
    "payable",
    "total",
    "amount",
    "amt",
    "gross total",
    "value",
  ],
  date: [
    "bill date",
    "invoice date",
    "inv date",
    "voucher date",
    "vch date",
    "document date",
    "doc date",
    "receipt date",
    "date",
    "billed on",
    "bill dt",
    "dt",
  ],
} as const;

const KEYS = ["number", "amount", "date"] as const;
/** The names are looked for in the first lines only. */
export const HEADER_LINES = 30;

export const columnLetter = (i: number): string =>
  (i >= 26 ? columnLetter(Math.floor(i / 26) - 1) : "") + String.fromCharCode(65 + (i % 26));

/** The index of the line with the column names, or -1 when the file has none. */
export function findHeader(rows: Line[], last: ColumnMap | null): number {
  const lastNames = last ? KEYS.map((k) => clean(last[k] ?? "")).filter(Boolean) : [];
  const usual = new Set<string>(KEYS.flatMap((k) => USUAL[k]));
  let best = -1;
  let bestScore = 0;
  rows.slice(0, HEADER_LINES).forEach((r, i) => {
    const filled = r.cells.filter((c) => c.text.trim() !== "");
    const names = filled.map((c) => clean(c.text));
    // A line with a number or a day in it is a bill, not a line of names, unless two names are known.
    if (
      names.filter((n) => usual.has(n) || lastNames.includes(n)).length < 2 &&
      filled.some((c) => c.number !== undefined || c.day || /^[-₹]?[\d.,/-]+$/.test(c.text.trim()))
    )
      return;
    const known = names.filter((n) => lastNames.includes(n)).length * 100;
    const common = names.filter((n) => usual.has(n)).length * 10;
    // Without a known name, a line of names has at least two texts and no digits.
    const plain = filled.length > 1 && !filled.some((c) => /\d/.test(c.text));
    const score = known + common || (plain ? 1 : 0);
    if (score > bestScore) {
      best = i;
      bestScore = score;
    }
  });
  return best;
}

export function columnLabels(rows: Line[], header: number): ColumnLabel[] {
  const width = rows.reduce((w, r) => Math.max(w, r.cells.length), 0);
  const seen = new Set<string>();
  return Array.from({ length: width }, (_, i) => {
    const letter = columnLetter(i);
    const raw = header < 0 ? "" : (rows[header]?.cells[i]?.text ?? "");
    const name = raw.replace(/\s+/g, " ").trim().slice(0, 180) || null;
    let value = name ?? `Column ${letter}`;
    if (seen.has(value)) value = `${value} (${letter})`;
    seen.add(value);
    return { value, name, letter };
  });
}

export function guessColumns(labels: ColumnLabel[], last: ColumnMap | null): Columns {
  const values = labels.map((l) => clean(l.value));
  const out: Columns = { number: -1, amount: -1, date: -1 };
  const taken = new Set<number>();
  const take = (k: (typeof KEYS)[number], i: number) => {
    if (i < 0 || taken.has(i)) return;
    out[k] = i;
    taken.add(i);
  };
  if (last) for (const k of KEYS) if (last[k]) take(k, values.indexOf(clean(last[k])));
  for (const k of KEYS) {
    if (out[k] >= 0) continue;
    // Last time the person matched without days: that was their choice.
    if (k === "date" && last && out.number >= 0 && out.amount >= 0) continue;
    for (const name of USUAL[k]) {
      const i = values.findIndex((v, n) => v === name && !taken.has(n));
      if (i >= 0) {
        take(k, i);
        break;
      }
    }
  }
  return out;
}
