import type { Formats } from "@/core/regional/bound";
import {
  cellText,
  footOf,
  isNumeric,
  toNumber,
  type Cell,
  type FileDocument,
  type Sink,
  type ValueType,
} from "./document";

// The CSV file. Amounts and counts are plain numbers ("1250.50"), so any program can add them up;
// days and times are in the company's formats. Text a person typed can start with = + - or @, which a
// spreadsheet may run as a formula: those cells get an apostrophe in front (DL-1496, DL-5842).

// A semicolon is quoted too: in many countries a spreadsheet splits a line on it. The wide signs of
// Japanese and Chinese keyboards count as signs, also behind marks nobody sees.
const escape = (s: string) => (/[",;\n\r]/.test(s) ? `"${s.replace(/"/g, '""')}"` : s);
const FORMULA = /^(?:[\t\r]|[\s\p{C}]*[=+\-@\uFF1D\uFF0B\uFF0D\uFF20])/u;
export const csvText = (s: string): string => escape(FORMULA.test(s) ? `'${s}` : s);

function csvValue(v: Cell, type: ValueType, f: Formats, doc: FileDocument): string {
  if (v === null || v === "") return "";
  if (type === "duration") return csvText(cellText(v, type, f, doc.words));
  if (isNumeric(type)) {
    const n = toNumber(v);
    if (n === null) return csvText(String(v));
    return type === "money" ? n.toFixed(2) : String(n);
  }
  return csvText(cellText(v, type, f, doc.words));
}

/** Writes the file and says how many rows it holds. */
export async function writeCsv(doc: FileDocument, f: Formats, sink: Sink): Promise<number> {
  const enc = new TextEncoder();
  const line = (cells: string[]) => `${cells.join(",")}\r\n`;
  let rows = 0;
  let head = "\uFEFF" + line([csvText(doc.company)]) + line([csvText(doc.title)]);
  for (const l of doc.lines) head += line([csvText(l)]);
  head += line([csvText(doc.note)]);
  await sink(enc.encode(head));
  for (const s of doc.sections) {
    await sink(
      enc.encode(
        line([]) +
          (s.heading ? line([csvText(s.heading)]) : "") +
          line(s.columns.map((c) => csvText(c.label))),
      ),
    );
    for await (const piece of s.rows) {
      let text = "";
      for (const r of piece)
        text += line(s.columns.map((c, i) => csvValue(r[i] ?? null, c.type, f, doc)));
      rows += piece.length;
      if (text) await sink(enc.encode(text));
    }
    let foot = "";
    if (s.totals && s.count > 0) {
      const cells = s.columns.map((c, i) => csvValue(s.totals![i] ?? null, c.type, f, doc));
      if (!cells[0]) cells[0] = csvText(doc.words.total);
      foot += line(cells);
    }
    const under = footOf(s, doc.words);
    if (under) foot += line([csvText(under)]);
    await sink(enc.encode(foot));
  }
  return rows;
}
