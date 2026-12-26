// Reads a CSV or Excel (.xlsx) file a person chose, in their browser, into lines of cells. It says
// what a cell IS (a number, a day, a formula nobody worked out) and which line of the file it is on,
// and never guesses what a text means: that is for the screen that uses it.
import { columnIndex, decodeXml, textOf, unzip } from "./zip";

export interface Cell {
  /** What the file shows, as far as it can be known. */
  text: string;
  /** Excel only: the cell holds a number. */
  number?: number;
  /** Excel only: the cell holds a day ("2026-04-30"). */
  day?: string;
  /** Excel only: letters the number's format shows beside it (" Cr"), which are not in the number. */
  beside?: string;
  /** Excel only: a formula with an error or with no saved answer. */
  noAnswer?: true;
}
export interface Line {
  /** The line number a person sees when they open the file. */
  line: number;
  cells: Cell[];
}
export interface Table {
  /** The sheets that hold anything, in the file's order. A CSV file has one, with no name. */
  sheets: Array<{ name: string; rows: Line[] }>;
  /** CSV only: a quote mark did not close its cell properly, so it was read as a plain letter. */
  brokenQuote: boolean;
  /** In a CSV a cell is known by the separators before it alone, so one too many moves the rest. */
  from: "csv" | "excel";
}

export type TableProblem =
  "old_excel" | "web_page" | "not_a_table" | "broken" | "empty" | "too_big";
export class TableError extends Error {
  constructor(readonly code: TableProblem) {
    super(code);
  }
}

export async function readTable(file: { arrayBuffer(): Promise<ArrayBuffer> }): Promise<Table> {
  const buf = await file.arrayBuffer();
  const b = new Uint8Array(buf);
  let table: Table;
  if (b[0] === 0x50 && b[1] === 0x4b) table = await excelTable(buf);
  // The old Excel format, and also a new one locked with a password.
  else if (b[0] === 0xd0 && b[1] === 0xcf && b[2] === 0x11 && b[3] === 0xe0)
    throw new TableError("old_excel");
  else table = csvTable(decodeText(b));
  if (!table.sheets.length) throw new TableError("empty");
  return table;
}

// ------------------------------------------------------------------------------------- text

/** The file as text: by its mark, else as UTF-16 when it looks like it, else UTF-8, else Windows. */
function decodeText(b: Uint8Array): string {
  if (b[0] === 0xff && b[1] === 0xfe) return new TextDecoder("utf-16le").decode(b);
  if (b[0] === 0xfe && b[1] === 0xff) return new TextDecoder("utf-16be").decode(b);
  const head = b.subarray(0, 2000);
  let even = 0;
  let odd = 0;
  head.forEach((v, i) => {
    if (v === 0) {
      if (i % 2) odd += 1;
      else even += 1;
    }
  });
  if (even + odd) {
    const half = head.length / 2;
    if (odd > half * 0.6 && even < half * 0.1) return new TextDecoder("utf-16le").decode(b);
    if (even > half * 0.6 && odd < half * 0.1) return new TextDecoder("utf-16be").decode(b);
    throw new TableError("not_a_table");
  }
  try {
    return new TextDecoder("utf-8", { fatal: true }).decode(b);
  } catch {
    return new TextDecoder("windows-1252").decode(b);
  }
}

// The comma last: between equals it is the decimal sign of an amount (101;1180,50).
const SEPARATORS = [";", "\t", "|", ","] as const;

/** What separates the columns: the sign that cuts the first lines into the same number of parts. */
function findSeparator(text: string): string {
  const head = text.slice(0, 64 * 1024);
  let best = ",";
  let bestScore = 0;
  for (const sep of SEPARATORS) {
    const widths = parse(head, sep, 40).rows.map((r) => r.cells.length);
    const often = new Map<number, number>();
    for (const w of widths) if (w > 1) often.set(w, (often.get(w) ?? 0) + 1);
    // Lines of the same width count most; more columns decide between equals.
    const score = Math.max(0, ...[...often].map(([w, n]) => n * 100 + Math.min(w, 99)));
    if (score > bestScore) {
      best = sep;
      bestScore = score;
    }
  }
  return best;
}

function csvTable(raw: string): Table {
  let text = raw.replace(/^\uFEFF/, "");
  if (/^\s*<(!doctype|html|\?xml|table|head|body)/i.test(text)) throw new TableError("web_page");
  if (text.startsWith("%PDF")) throw new TableError("not_a_table");
  let first = 1;
  let sep: string | undefined;
  const told = /^"?sep=(.)"?\r?\n/i.exec(text);
  if (told) {
    sep = told[1]!;
    text = text.slice(told[0].length);
    first = 2;
  }
  const out = parse(text, sep ?? findSeparator(text), Infinity, first);
  return {
    sheets: out.rows.length ? [{ name: "", rows: out.rows }] : [],
    brokenQuote: out.broken,
    from: "csv",
  };
}

/** ="0012" is how some programs keep Excel from changing 0012 to 12. */
const plain = (s: string): Cell => ({ text: /^="([^"]*)"$/.exec(s)?.[1] ?? s });

/**
 * A quote mark can also stand for "the same as above". Between two of those lies what is no cell: the
 * end of one line and the start of the next.
 */
const isDitto = (field: string, sep: string) =>
  /[\r\n]/.test(field) &&
  field.includes(sep) &&
  [sep, "\r", "\n"].includes(field[0]!) &&
  [sep, "\r", "\n"].includes(field[field.length - 1]!);

/** Nothing or a few spaces before a quote mark: it still opens the cell. */
const isBlank = (field: string) => field.length < 20 && /^ *$/.test(field);

function parse(src: string, sep: string, most: number, first = 1) {
  const rows: Line[] = [];
  let cells: Cell[] = [];
  let field = "";
  let quoted = false;
  let line = first;
  let rowLine = first;
  let broken = false;
  // Where the open quote started, to go back to when it is never closed.
  let open = { at: -1, line: 0 };
  let literal = -1;
  // A quote that closes nothing: read it as a letter and go on from there, so it takes no line with it.
  const reopen = () => {
    broken = true;
    quoted = false;
    literal = open.at;
    line = open.line;
    field = "";
    return open.at;
  };
  const endRow = () => {
    cells.push(plain(field));
    field = "";
    if (cells.some((c) => c.text.trim() !== "")) rows.push({ line: rowLine, cells });
    cells = [];
  };
  for (let i = 0; i <= src.length; i += 1) {
    if (i === src.length) {
      if (!quoted) break;
      i = reopen();
    }
    const ch = src[i]!;
    if (quoted) {
      if (ch === '"') {
        if (src[i + 1] === '"') {
          field += '"';
          i += 1;
        } else {
          // Only the end of the cell may follow, with spaces at most.
          let next = i + 1;
          while (src[next] === " ") next += 1;
          const end = src[next];
          if (
            (end === undefined || end === sep || end === "\n" || end === "\r") &&
            !isDitto(field, sep)
          ) {
            quoted = false;
            i = next - 1;
          } else i = reopen() - 1;
        }
      } else {
        if (ch === "\n" || (ch === "\r" && src[i + 1] !== "\n")) line += 1;
        field += ch;
      }
    } else if (ch === '"' && i !== literal && isBlank(field)) {
      quoted = true;
      field = "";
      open = { at: i, line };
    } else if (ch === sep) {
      cells.push(plain(field));
      field = "";
    } else if (ch === "\n" || ch === "\r") {
      if (ch === "\r" && src[i + 1] === "\n") i += 1;
      endRow();
      line += 1;
      rowLine = line;
      if (rows.length >= most) return { rows, broken };
    } else field += ch;
  }
  endRow();
  return { rows, broken };
}

// ------------------------------------------------------------------------------------ Excel

const WANTED =
  /^xl\/(sharedStrings|workbook|styles)\.xml$|^xl\/worksheets\/[^/]+\.xml$|^xl\/_rels\/workbook\.xml\.rels$/i;

async function excelTable(buf: ArrayBuffer): Promise<Table> {
  let files: Map<string, Uint8Array>;
  try {
    files = await unzip(buf, (n) => WANTED.test(n));
  } catch (e) {
    throw new TableError((e as Error).message === "too_big" ? "too_big" : "broken");
  }
  // Some programs write every part with a prefix (<x:row>): the same without it.
  const part = (name: string) => {
    const f = files.get(name);
    return f
      ? new TextDecoder().decode(f).replace(/<(\/?)[A-Za-z][\w.-]*:(?=[A-Za-z])/g, "<$1")
      : null;
  };
  const book = part("xl/workbook.xml");
  if (!book) throw new TableError("not_a_table");
  const rels = new Map<string, string>();
  for (const m of (part("xl/_rels/workbook.xml.rels") ?? "").matchAll(/<Relationship\b([^>]*)>/g)) {
    const id = /\bId="([^"]+)"/.exec(m[1]!)?.[1];
    const target = /\bTarget="([^"]+)"/.exec(m[1]!)?.[1];
    if (id && target) rels.set(id, `xl/${target.replace(/^\/?(xl\/)?/, "")}`);
  }
  const shared = [
    ...(part("xl/sharedStrings.xml") ?? "").matchAll(/<si\b[^>]*?(?:\/>|>([\s\S]*?)<\/si>)/g),
  ].map(
    // The small reading aid above East Asian text is not part of the text.
    (m) => textOf((m[1] ?? "").replace(/<rPh\b[\s\S]*?<\/rPh>/g, "")),
  );
  const looks = cellLooks(part("xl/styles.xml") ?? "");
  const from1904 = /<workbookPr\b[^>]*\bdate1904="(1|true)"/.test(book);

  const sheets: Table["sheets"] = [];
  for (const m of book.matchAll(/<sheet\b([^>]*)>/g)) {
    const at = m[1]!;
    if (/\bstate="(hidden|veryHidden)"/.test(at)) continue;
    const xml = part(rels.get(/\b[\w]+:id="([^"]+)"/.exec(at)?.[1] ?? "") ?? "");
    if (xml === null) continue;
    const rows = sheetRows(xml, shared, looks, from1904);
    if (rows.length) sheets.push({ name: decodeXml(/\bname="([^"]*)"/.exec(at)?.[1] ?? ""), rows });
  }
  return { sheets, brokenQuote: false, from: "excel" };
}

type Look =
  | { kind: "day" }
  /** Text around digits, or a number filled up with zeros: 12 is shown as INV-0012 or 00-12. */
  | { kind: "digits"; parts: Array<string | number>; letters: string }
  | { kind: "beside"; text: string }
  | null;

/**
 * The parts of a number format: text ("INV-", \\/ and plain signs), room for another sign (_) and *-),
 * and digits (000, # or General).
 */
const FORMAT_PART = /"([^"]*)"|\\(.)|[_*].|([-/(): ])|(0+)|(#+|General)/gi;

/** Text and widths, when a format is nothing but whole numbers with text around or between them. */
function digitsLook(code: string): Look {
  const parts: Array<string | number> = [];
  let end = 0;
  for (const m of code.matchAll(FORMAT_PART)) {
    if (m.index !== end) return null;
    end += m[0].length;
    const text = m[1] ?? m[2] ?? m[3];
    if (text !== undefined) parts.push(text);
    else if (m[4]) parts.push(m[4].length);
    else if (m[5]) parts.push(0);
  }
  const widths = parts.filter((p) => typeof p === "number");
  const text = parts.filter((p) => typeof p === "string").join("");
  if (end !== code.length || !widths.length || (widths.length > 1 && widths.includes(0)))
    return null;
  if (widths.length === 1 && widths[0]! < 2 && !text.trim()) return null;
  return { kind: "digits", parts, letters: /[a-z]/i.test(text) ? text : "" };
}

/** The digits of a whole number in their places, from the right. */
function placeDigits(parts: Array<string | number>, digits: string): string {
  const widths = parts.filter((p) => typeof p === "number");
  let left = digits.padStart(
    widths.reduce((n, w) => n + w, 0),
    "0",
  );
  const groups: string[] = [];
  for (const w of widths.slice(1).reverse()) {
    groups.unshift(left.slice(-w));
    left = left.slice(0, -w);
  }
  groups.unshift(left);
  return parts.map((p) => (typeof p === "string" ? p : groups.shift())).join("");
}

/** For each cell style: whether its number is shown as a day, or filled up with zeros. */
function cellLooks(styles: string): Look[] {
  const codes = new Map<number, string>();
  for (const m of styles.matchAll(/<numFmt\b([^>]*)>/g)) {
    const id = Number(/\bnumFmtId="(\d+)"/.exec(m[1]!)?.[1]);
    codes.set(id, decodeXml(/\bformatCode="([^"]*)"/.exec(m[1]!)?.[1] ?? ""));
  }
  const list = /<cellXfs\b[^>]*>([\s\S]*?)<\/cellXfs>/.exec(styles)?.[1] ?? "";
  return [...list.matchAll(/<xf\b([^>]*)>/g)].map((m): Look => {
    const id = Number(/\bnumFmtId="(\d+)"/.exec(m[1]!)?.[1] ?? 0);
    if ((id >= 14 && id <= 17) || id === 22) return { kind: "day" };
    const code = (codes.get(id) ?? "").split(";")[0]!;
    const digits = digitsLook(code);
    if (digits) return digits;
    const bare = code.replace(/"[^"]*"|\\.|\[[^\]]*\]|_./g, "").toLowerCase();
    if (/[yd]/.test(bare) && !/[0#]/.test(bare)) return { kind: "day" };
    const text = [...code.matchAll(/"([^"]*)"|\\(.)|[_*]./g)]
      .map((q) => q[1] ?? q[2] ?? "")
      .join("");
    return text.trim() ? { kind: "beside", text } : null;
  });
}

/** Days are counted from 30 Dec 1899, or from 1 Jan 1904 in some files. */
function serialDay(n: number, from1904: boolean): string | undefined {
  const days = Math.floor(n + 1e-7) + (from1904 ? 1462 : 0);
  // Before 1 Mar 1900 Excel's own count is wrong, and no bill is that old.
  if (days < 61 || days > 2958465) return undefined;
  return new Date(Date.UTC(1899, 11, 30) + days * 86_400_000).toISOString().slice(0, 10);
}

/** A number as a person typed it: no ".0" and no exponent. */
function numberText(n: number): string {
  if (Number.isInteger(n)) return Math.abs(n) < 1e21 ? BigInt(n).toString() : String(n);
  return String(Number(n.toPrecision(15)));
}

const MAX_COLUMNS = 500;
const NOTHING: Cell = { text: "" };

function sheetRows(xml: string, shared: string[], looks: Look[], from1904: boolean): Line[] {
  const rows: Line[] = [];
  let last = 0;
  for (const rm of xml.matchAll(/<row\b([^>]*?)(?:\/>|>([\s\S]*?)<\/row>)/g)) {
    const line = Number(/\br="(\d+)"/.exec(rm[1]!)?.[1] ?? last + 1);
    last = line;
    const cells: Cell[] = [];
    for (const cm of (rm[2] ?? "").matchAll(/<c\b([^>]*?)(?:\/>|>([\s\S]*?)<\/c>)/g)) {
      const at = cm[1]!;
      const body = cm[2] ?? "";
      const ref = /\br="([A-Z]+)\d+"/.exec(at)?.[1];
      const idx = ref ? columnIndex(ref) : cells.length;
      const cell = readCell(at, body, shared, looks, from1904);
      // A sheet can be 16,384 columns wide with nothing in them but colour.
      if ((cell.text === "" && !cell.noAnswer) || idx >= MAX_COLUMNS) {
        if (!ref) cells.push(NOTHING);
        continue;
      }
      while (cells.length < idx) cells.push(NOTHING);
      cells[idx] = cell;
    }
    if (cells.some((c) => c.text.trim() !== "" || c.noAnswer)) rows.push({ line, cells });
  }
  return rows;
}

function readCell(
  at: string,
  body: string,
  shared: string[],
  looks: Look[],
  from1904: boolean,
): Cell {
  const type = /\bt="([^"]+)"/.exec(at)?.[1];
  const v = /<v\b[^>]*>([\s\S]*?)<\/v>/.exec(body)?.[1];
  if (type === "s") return { text: shared[Number(v)] ?? "" };
  if (type === "inlineStr") return { text: textOf(body) };
  if (type === "e") return { text: decodeXml(v ?? ""), noAnswer: true };
  if (type === "str") return { text: decodeXml(v ?? "") };
  if (type === "b") return { text: v === "1" ? "TRUE" : "FALSE" };
  if (type === "d") return { text: v ?? "", day: /^\d{4}-\d\d-\d\d/.exec(v ?? "")?.[0] };
  if (v === undefined || v.trim() === "")
    return /<f\b/.test(body) ? { text: "", noAnswer: true } : { text: "" };
  const n = Number(decodeXml(v));
  if (!Number.isFinite(n)) return { text: decodeXml(v) };
  const look = looks[Number(/\bs="(\d+)"/.exec(at)?.[1] ?? -1)] ?? null;
  if (look?.kind === "day") {
    const day = serialDay(n, from1904);
    if (day) return { text: day, day };
  }
  const text = numberText(n);
  if (look?.kind === "digits")
    return {
      text: n >= 0 && Number.isInteger(n) ? placeDigits(look.parts, text) : text,
      number: n,
      ...(look.letters ? { beside: look.letters } : {}),
    };
  if (look?.kind === "beside") return { text, number: n, beside: look.text };
  return { text, number: n };
}
