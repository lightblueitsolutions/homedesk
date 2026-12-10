import { normalisePhone } from "./phone";

/** The columns of a customer import file (Phase 1 section 6.4). */
export const IMPORT_FIELDS = [
  "mobile",
  "name",
  "alternate_phone",
  "address",
  "pin_code",
  "map_link",
  "notes",
  "flags",
] as const;
export type ImportField = (typeof IMPORT_FIELDS)[number];
export const REQUIRED_IMPORT_FIELDS: ImportField[] = ["mobile", "name"];
export const MAX_IMPORT_ROWS = 5000;

/** Reads CSV text (commas, quoted fields with "" escapes, CRLF or LF). Blank lines are skipped. */
export function parseCsv(text: string): string[][] {
  const rows: string[][] = [];
  let row: string[] = [];
  let field = "";
  let quoted = false;
  const src = text.replace(/^﻿/, "");
  for (let i = 0; i < src.length; i += 1) {
    const ch = src[i];
    if (quoted) {
      if (ch === '"') {
        if (src[i + 1] === '"') {
          field += '"';
          i += 1;
        } else quoted = false;
      } else field += ch;
    } else if (ch === '"' && field === "") quoted = true;
    else if (ch === ",") {
      row.push(field);
      field = "";
    } else if (ch === "\n" || ch === "\r") {
      if (ch === "\r" && src[i + 1] === "\n") i += 1;
      row.push(field);
      if (row.some((c) => c.trim() !== "")) rows.push(row);
      row = [];
      field = "";
    } else field += ch;
  }
  row.push(field);
  if (row.some((c) => c.trim() !== "")) rows.push(row);
  return rows;
}

const ALIASES: Record<ImportField, string[]> = {
  mobile: ["mobile", "mobile number", "phone", "phone number", "contact", "number"],
  name: ["name", "full name", "customer name"],
  alternate_phone: ["alternate phone", "alternate", "alt phone", "other phone", "phone 2"],
  address: ["address", "address line", "full address"],
  pin_code: ["pin code", "pincode", "pin", "postal code", "zip"],
  map_link: ["map link", "map", "location", "google maps", "location link"],
  notes: ["notes", "note", "remarks", "comments"],
  flags: ["flags", "flag", "tags"],
};

/** Column mapping: file column index for each field, or -1. Guessed from the header row. */
export type ColumnMapping = Record<ImportField, number>;

export function guessMapping(header: string[]): ColumnMapping {
  const clean = header.map((h) => h.trim().toLowerCase().replace(/[_-]+/g, " "));
  const mapping = {} as ColumnMapping;
  for (const f of IMPORT_FIELDS) {
    mapping[f] = clean.findIndex((h) => ALIASES[f].includes(h));
  }
  return mapping;
}

export interface ImportRow {
  line: number;
  mobile: string;
  name: string;
  alternate_phone?: string;
  address?: string;
  pin_code?: string;
  map_link?: string;
  notes?: string;
  flags?: string;
}

/** Turns the file's data rows into import rows. `line` is the line number in the file (header = 1). */
export function toImportRows(rows: string[][], mapping: ColumnMapping): ImportRow[] {
  return rows.map((cells, i) => {
    const get = (f: ImportField) => (mapping[f] >= 0 ? (cells[mapping[f]] ?? "").trim() : "");
    const r: ImportRow = { line: i + 2, mobile: get("mobile"), name: get("name") };
    for (const f of [
      "alternate_phone",
      "address",
      "pin_code",
      "map_link",
      "notes",
      "flags",
    ] as const) {
      const v = get(f);
      if (v) r[f] = v;
    }
    return r;
  });
}

export function missingRequired(mapping: ColumnMapping): ImportField[] {
  return REQUIRED_IMPORT_FIELDS.filter((f) => mapping[f] < 0);
}

export interface ImportError {
  line: number;
  message: string;
}

/**
 * Quick checks before the file is sent, so obvious mistakes show at once. The server checks again.
 * `postalPattern` is the company country's postal code pattern (standard 12.5): null when the
 * country uses none, undefined when not known (then any postal code passes here).
 */
export function precheckRow(
  row: ImportRow,
  countryCode = "+91",
  postalPattern?: string | null,
): string | null {
  const m = normalisePhone(row.mobile, countryCode);
  if (!m || !/^[0-9]{6,15}$/.test(m) || (countryCode === "+91" && m.length !== 10))
    return "invalidMobile";
  if (!row.name) return "missingName";
  const pin = (row.pin_code ?? "").trim();
  const pinForm =
    postalPattern && !postalPattern.includes(" ")
      ? pin.replace(/\s+/g, "").toUpperCase()
      : pin.replace(/\s+/g, " ").toUpperCase();
  if (postalPattern === null && pin) return "pinNotUsed";
  if (row.address && postalPattern && !new RegExp(postalPattern).test(pinForm))
    return "addressNeedsPin";
  if (row.address && postalPattern === undefined && !pin) return "addressNeedsPin";
  if (!row.address && row.pin_code) return "pinNeedsAddress";
  return null;
}

/**
 * One CSV cell. A cell a spreadsheet would run as a formula (starting with = + - @, a tab or a
 * carriage return) gets a leading apostrophe, so opening the file never runs anything.
 */
export function esc(value: string): string {
  const v = /^[=+\-@\t\r]/.test(value) ? `'${value}` : value;
  return /[",\n\r]/.test(v) ? `"${v.replace(/"/g, '""')}"` : v;
}

/** The error file: the original rows that failed, with the reason in a last column. */
export function buildErrorCsv(
  header: string[],
  rows: string[][],
  errors: ImportError[],
  reasonHeader: string,
): string {
  const out = [[...header, reasonHeader].map(esc).join(",")];
  for (const e of [...errors].sort((a, b) => a.line - b.line)) {
    const cells = rows[e.line - 2] ?? [];
    out.push([...cells, e.message].map((c) => esc(String(c ?? ""))).join(","));
  }
  return `${out.join("\r\n")}\r\n`;
}
