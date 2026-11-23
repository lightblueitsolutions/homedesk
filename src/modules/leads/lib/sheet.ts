// Reading a lead import file in the browser (Phase 2 section 4.5: CSV or Excel .xlsx, up to 5,000
// rows), so the person maps columns and sees a preview before anything is sent. The server checks
// every row again. No library: CSV reuses the customers import's reader, and an .xlsx file is a zip
// of XML parts that the browser unzips itself (DecompressionStream, Chrome and Safari).
import { esc, parseCsv } from "@/modules/customers/lib/csv";
import { normalisePhone, isCompleteMobile } from "@/modules/customers/lib/phone";

export { parseCsv, esc };

export const LEAD_FIELDS = ["mobile", "name", "area_text", "pin_code", "notes"] as const;
export type LeadField = (typeof LEAD_FIELDS)[number];
export type LeadMapping = Record<LeadField, number>;

const ALIASES: Record<LeadField, string[]> = {
  mobile: [
    "mobile",
    "mobile number",
    "mobile no",
    "phone",
    "phone number",
    "contact",
    "number",
    "whatsapp",
  ],
  name: ["name", "full name", "customer name", "lead name", "patient name"],
  area_text: ["area", "locality", "location", "place", "city", "area pin code"],
  pin_code: ["pin code", "pincode", "pin", "postal code", "zip"],
  notes: ["notes", "note", "remarks", "comments"],
};

/** Column for each field, guessed from the header row (-1 when not in the file). */
export function guessLeadMapping(header: string[]): LeadMapping {
  const clean = header.map((h) =>
    h
      .trim()
      .toLowerCase()
      .replace(/[_\-./]+/g, " ")
      .replace(/\s+/g, " "),
  );
  const out = {} as LeadMapping;
  for (const f of LEAD_FIELDS) out[f] = clean.findIndex((h) => ALIASES[f].includes(h));
  return out;
}

export interface LeadImportRow {
  /** Line in the file (the header is line 1). */
  row: number;
  mobile: string;
  name?: string;
  area_text?: string;
  pin_code?: string;
  notes?: string;
}

/** The file's data rows as import rows. Rows with no mapped value at all are left out. */
export function toLeadRows(rows: string[][], mapping: LeadMapping): LeadImportRow[] {
  const out: LeadImportRow[] = [];
  rows.forEach((cells, i) => {
    const get = (f: LeadField) => (mapping[f] >= 0 ? (cells[mapping[f]] ?? "").trim() : "");
    const r: LeadImportRow = { row: i + 2, mobile: get("mobile") };
    for (const f of ["name", "area_text", "pin_code", "notes"] as const) {
      const v = get(f);
      if (v) r[f] = v;
    }
    if (r.mobile || r.name || r.area_text || r.pin_code || r.notes) out.push(r);
  });
  return out;
}

export interface PreviewCounts {
  rows: number;
  /** Rows the server will refuse for sure (bad mobile, bad pin code, text too long). */
  invalid: Array<{ row: number; problem: "mobile_invalid" | "pin_invalid" | "text_too_long" }>;
  /** Extra rows folded into an earlier row with the same mobile. */
  merged: number;
  /** Leads the file would make, before mobiles already open as leads are skipped. */
  leads: number;
}

/** The same checks the database makes, so the preview shows what will happen. */
export function precheckLeadRow(
  r: LeadImportRow,
  countryCode: string,
): PreviewCounts["invalid"][number]["problem"] | null {
  const m = normalisePhone(r.mobile, countryCode);
  if (!m || !/^[0-9]{6,15}$/.test(m) || !isCompleteMobile(m, countryCode)) return "mobile_invalid";
  if ((r.name?.length ?? 0) > 120 || (r.area_text?.length ?? 0) > 120) return "text_too_long";
  if ((r.notes?.length ?? 0) > 2000) return "text_too_long";
  if (r.pin_code && !/^[0-9A-Za-z -]{3,10}$/.test(r.pin_code)) return "pin_invalid";
  return null;
}

export function previewCounts(rows: LeadImportRow[], countryCode: string): PreviewCounts {
  const invalid: PreviewCounts["invalid"] = [];
  const seen = new Set<string>();
  let merged = 0;
  for (const r of rows) {
    const p = precheckLeadRow(r, countryCode);
    if (p) {
      invalid.push({ row: r.row, problem: p });
      continue;
    }
    const m = normalisePhone(r.mobile, countryCode)!;
    if (seen.has(m)) merged += 1;
    else seen.add(m);
  }
  return { rows: rows.length, invalid, merged, leads: seen.size };
}

/**
 * One row per mobile for the whole file, before it is sent in parts: the first row, with empty
 * fields filled from the later rows (the database does the same within each part). Rows that fail
 * the checks are kept as they are, so the server lists them with their problem.
 */
export function mergeLeadRows(
  rows: LeadImportRow[],
  countryCode: string,
): { rows: LeadImportRow[]; merged: number } {
  const byMobile = new Map<string, LeadImportRow>();
  const out: LeadImportRow[] = [];
  let merged = 0;
  for (const r of rows) {
    if (precheckLeadRow(r, countryCode)) {
      out.push(r);
      continue;
    }
    const m = normalisePhone(r.mobile, countryCode)!;
    const first = byMobile.get(m);
    if (!first) {
      const copy = { ...r };
      byMobile.set(m, copy);
      out.push(copy);
      continue;
    }
    merged += 1;
    for (const f of ["name", "area_text", "pin_code", "notes"] as const) {
      if (!first[f] && r[f]) first[f] = r[f];
    }
  }
  return { rows: out, merged };
}

/**
 * Parts small enough for one request: at most `maxRows` rows and `maxBytes` of JSON, counted in
 * UTF-8 bytes (a Malayalam letter is 3 bytes), half the server's 1 MB limit to leave room for the
 * request's own wrapping.
 */
export function chunkLeadRows(
  rows: LeadImportRow[],
  maxRows = 1000,
  maxBytes = 512 * 1024,
): LeadImportRow[][] {
  const parts: LeadImportRow[][] = [];
  const encoder = new TextEncoder();
  let part: LeadImportRow[] = [];
  let size = 0;
  for (const r of rows) {
    const n = encoder.encode(JSON.stringify(r)).length + 1;
    if (part.length && (part.length >= maxRows || size + n > maxBytes)) {
      parts.push(part);
      part = [];
      size = 0;
    }
    part.push(r);
    size += n;
  }
  if (part.length) parts.push(part);
  return parts;
}

export interface PartOutcome {
  batch_id: string;
  created: number;
  merged: number;
  skipped: Array<{ row: number; mobile: string }>;
  skipped_at_same_time: number;
  invalid: Array<{ row: number; mobile: string | null; problem: string }>;
}

export type PartResult<K extends string> =
  { ok: true; data: PartOutcome } | { ok: false; errors: K[] };

/**
 * Sends the parts one after the other. The later parts carry the first part's batch and the
 * number of leads made so far, so one file stays one import and the round-robin carries on. Stops
 * at the first part that fails (or throws) and says how many rows were sent before it.
 */
export async function importInParts<K extends string>(
  parts: LeadImportRow[][],
  send: (rows: LeadImportRow[], batchId: string | null, rrOffset: number) => Promise<PartResult<K>>,
  onProgress?: (done: number) => void,
): Promise<{ total: PartOutcome | null; errors: K[] | null; failed: boolean; sentRows: number }> {
  let total: PartOutcome | null = null;
  let sentRows = 0;
  for (const part of parts) {
    let r: PartResult<K>;
    try {
      r = await send(part, total?.batch_id ?? null, total?.created ?? 0);
    } catch {
      return { total, errors: null, failed: true, sentRows };
    }
    if (!r.ok) return { total, errors: r.errors, failed: true, sentRows };
    const d = r.data;
    total = total
      ? {
          batch_id: total.batch_id,
          created: total.created + d.created,
          merged: total.merged + d.merged,
          skipped: [...total.skipped, ...d.skipped],
          skipped_at_same_time: total.skipped_at_same_time + d.skipped_at_same_time,
          invalid: [...total.invalid, ...d.invalid],
        }
      : { ...d };
    sentRows += part.length;
    onProgress?.(sentRows);
  }
  return { total, errors: null, failed: false, sentRows };
}

/** The error file: the original rows the import did not take, with the reason in a last column. */
export function buildLeadErrorCsv(
  header: string[],
  rows: string[][],
  problems: Array<{ row: number; message: string }>,
  reasonHeader: string,
): string {
  const out = [[...header, reasonHeader].map(esc).join(",")];
  for (const e of [...problems].sort((a, b) => a.row - b.row)) {
    const cells = rows[e.row - 2] ?? [];
    out.push([...cells, e.message].map((c) => esc(String(c ?? ""))).join(","));
  }
  return `${out.join("\r\n")}\r\n`;
}

// ------------------------------------------------------------------------------------ xlsx

/** The files inside a zip, by name, as raw bytes (stored or deflated entries). */
export async function unzip(buf: ArrayBuffer): Promise<Map<string, Uint8Array>> {
  const bytes = new Uint8Array(buf);
  const view = new DataView(buf);
  // End of central directory: signature 0x06054b50, searched from the end (comment up to 64 KB).
  let eocd = -1;
  for (let i = bytes.length - 22; i >= Math.max(0, bytes.length - 65557); i -= 1) {
    if (view.getUint32(i, true) === 0x06054b50) {
      eocd = i;
      break;
    }
  }
  if (eocd < 0) throw new Error("not_a_zip");
  const count = view.getUint16(eocd + 10, true);
  let p = view.getUint32(eocd + 16, true);
  const out = new Map<string, Uint8Array>();
  const decoder = new TextDecoder();
  for (let n = 0; n < count; n += 1) {
    if (view.getUint32(p, true) !== 0x02014b50) throw new Error("bad_zip");
    const method = view.getUint16(p + 10, true);
    const size = view.getUint32(p + 20, true);
    const nameLen = view.getUint16(p + 28, true);
    const extraLen = view.getUint16(p + 30, true);
    const commentLen = view.getUint16(p + 32, true);
    const local = view.getUint32(p + 42, true);
    const name = decoder.decode(bytes.subarray(p + 46, p + 46 + nameLen));
    p += 46 + nameLen + extraLen + commentLen;
    if (
      !/^xl\/(sharedStrings\.xml|workbook\.xml|worksheets\/sheet\d+\.xml|_rels\/workbook\.xml\.rels)$/.test(
        name,
      )
    )
      continue;
    const lNameLen = view.getUint16(local + 26, true);
    const lExtraLen = view.getUint16(local + 28, true);
    const start = local + 30 + lNameLen + lExtraLen;
    const raw = bytes.subarray(start, start + size);
    if (method === 0) out.set(name, raw);
    else if (method === 8) out.set(name, await inflateRaw(raw));
    else throw new Error("zip_method");
  }
  return out;
}

async function inflateRaw(data: Uint8Array): Promise<Uint8Array> {
  const source = new ReadableStream<Uint8Array>({
    start(controller) {
      controller.enqueue(data);
      controller.close();
    },
  });
  const out = source.pipeThrough(
    new DecompressionStream("deflate-raw") as unknown as ReadableWritablePair<
      Uint8Array,
      Uint8Array
    >,
  );
  const chunks: Uint8Array[] = [];
  const reader = out.getReader();
  for (;;) {
    const { done, value } = await reader.read();
    if (done) break;
    chunks.push(value);
  }
  const all = new Uint8Array(chunks.reduce((n, c) => n + c.length, 0));
  let p = 0;
  for (const c of chunks) {
    all.set(c, p);
    p += c.length;
  }
  return all;
}

const decodeXml = (s: string) =>
  s.replace(/&(lt|gt|amp|quot|apos|#\d+|#x[0-9a-fA-F]+);/g, (_, e: string) => {
    if (e === "lt") return "<";
    if (e === "gt") return ">";
    if (e === "amp") return "&";
    if (e === "quot") return '"';
    if (e === "apos") return "'";
    return String.fromCodePoint(e[1] === "x" ? parseInt(e.slice(2), 16) : parseInt(e.slice(1), 10));
  });

/** The text of every <t> inside an element (rich text runs are joined). */
const textOf = (xml: string) =>
  [...xml.matchAll(/<t(?:\s[^>]*)?>([\s\S]*?)<\/t>/g)].map((m) => decodeXml(m[1] ?? "")).join("");

/** Column letters of a cell reference ("C12") as a zero-based index. */
function columnIndex(ref: string): number {
  const letters = /^[A-Z]+/.exec(ref)?.[0] ?? "A";
  let n = 0;
  for (const ch of letters) n = n * 26 + (ch.charCodeAt(0) - 64);
  return n - 1;
}

/** An Excel number as text the way a person typed it: no ".0", no exponent for phone numbers. */
function numberText(v: string): string {
  const n = Number(v);
  if (!Number.isFinite(n)) return v;
  if (Number.isInteger(n)) return BigInt(Math.round(n)).toString();
  return String(n);
}

/** The first worksheet of an .xlsx file as rows of text cells. Blank rows are skipped. */
export async function parseXlsx(buf: ArrayBuffer): Promise<string[][]> {
  const files = await unzip(buf);
  const text = (name: string) => {
    const f = files.get(name);
    return f ? new TextDecoder().decode(f) : null;
  };
  const shared = [...(text("xl/sharedStrings.xml") ?? "").matchAll(/<si>([\s\S]*?)<\/si>/g)].map(
    (m) => textOf(m[1] ?? ""),
  );
  // The first sheet in the workbook's order.
  let sheetPath = "xl/worksheets/sheet1.xml";
  const wb = text("xl/workbook.xml");
  const rels = text("xl/_rels/workbook.xml.rels");
  const firstRid = wb ? /<sheet\b[^>]*\br:id="([^"]+)"/.exec(wb)?.[1] : undefined;
  if (firstRid && rels) {
    const target = new RegExp(`<Relationship\\b[^>]*Id="${firstRid}"[^>]*Target="([^"]+)"`).exec(
      rels,
    )?.[1];
    if (target) sheetPath = `xl/${target.replace(/^\/?xl\//, "")}`;
  }
  const sheet =
    text(sheetPath) ?? [...files.entries()].find(([n]) => /sheet\d+\.xml$/.test(n))?.[1];
  if (!sheet) throw new Error("no_sheet");
  const xml = typeof sheet === "string" ? sheet : new TextDecoder().decode(sheet);

  const rows: string[][] = [];
  for (const rm of xml.matchAll(/<row\b[^>]*?(?:\/>|>([\s\S]*?)<\/row>)/g)) {
    const cells: string[] = [];
    for (const cm of (rm[1] ?? "").matchAll(/<c\b([^>]*?)(?:\/>|>([\s\S]*?)<\/c>)/g)) {
      const attrs = cm[1] ?? "";
      const body = cm[2] ?? "";
      const ref = /\br="([A-Z]+\d+)"/.exec(attrs)?.[1];
      const type = /\bt="([^"]+)"/.exec(attrs)?.[1];
      const idx = ref ? columnIndex(ref) : cells.length;
      const v = /<v>([\s\S]*?)<\/v>/.exec(body)?.[1];
      let value = "";
      if (type === "s") value = shared[Number(v)] ?? "";
      else if (type === "inlineStr") value = textOf(body);
      else if (type === "str" || type === "e") value = decodeXml(v ?? "");
      else if (type === "b") value = v === "1" ? "TRUE" : "FALSE";
      else if (v !== undefined) value = numberText(decodeXml(v));
      while (cells.length < idx) cells.push("");
      cells[idx] = value;
    }
    if (cells.some((c) => c.trim() !== "")) rows.push(cells);
  }
  return rows;
}

/** Reads a chosen file: .xlsx through the zip reader, anything else as CSV text. */
export async function readSheet(file: {
  name: string;
  text(): Promise<string>;
  arrayBuffer(): Promise<ArrayBuffer>;
}): Promise<string[][]> {
  if (/\.xlsx$/i.test(file.name)) return parseXlsx(await file.arrayBuffer());
  return parseCsv(await file.text());
}
