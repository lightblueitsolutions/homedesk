import { wallClock } from "@/core/regional/wall-clock";
import type { Formats } from "@/core/regional/bound";
import type { RegionalSettings } from "@/core/regional/formats";
import {
  footOf,
  isNumeric,
  toNumber,
  type Cell,
  type FileDocument,
  type FileSection,
  type Sink,
  type ValueType,
} from "./document";
import { ZipWriter } from "./zip";

// The Excel file. Amounts, counts and days are real numbers and dates, shown in the company's
// formats. Everything a person typed is text, also when it starts with = + - or @: it is stored as
// text and marked so that opening and leaving the cell does not turn it into a formula (DL-5842).
// One table for each sheet; a table longer than a sheet goes on in the next one.

/** Excel's own limit is 1,048,576 rows; the lines on top need some of them. */
export const MAX_SHEET_ROWS = 1_000_000;

export function columnName(i: number): string {
  let s = "";
  for (let n = i + 1; n > 0; n = Math.floor((n - 1) / 26))
    s = String.fromCharCode(65 + ((n - 1) % 26)) + s;
  return s;
}

/** Text as XML, without the letters XML cannot hold. */
const xml = (s: string) =>
  s

    .replace(
      /[\u0000-\u0008\u000B\u000C\u000E-\u001F\uFFFE\uFFFF]|[\uD800-\uDBFF](?![\uDC00-\uDFFF])|(?<![\uD800-\uDBFF])[\uDC00-\uDFFF]/g,
      "",
    )
    .slice(0, 32_767)
    .replace(/&/g, "&amp;")
    .replace(/</g, "&lt;")
    .replace(/>/g, "&gt;")
    .replace(/"/g, "&quot;");

const DATE_CODES: Record<RegionalSettings["dateFormat"], string> = {
  "DD/MM/YYYY": "dd\\/mm\\/yyyy",
  "MM/DD/YYYY": "mm\\/dd\\/yyyy",
  "YYYY-MM-DD": "yyyy\\-mm\\-dd",
  "DD-MM-YYYY": "dd\\-mm\\-yyyy",
  "DD.MM.YYYY": "dd\\.mm\\.yyyy",
  "D MMM YYYY": "d mmm yyyy",
};
const DECIMALS: Partial<Record<ValueType, string>> = {
  int: "",
  heat: "",
  money: ".00",
  decimal: ".##",
};
// Excel has no Indian grouping (12,34,567). A format with conditions would do, but it drops the minus
// sign and stops at crores, so each cell gets the format of its own size: from 1 lakh, from 1 crore,
// from 100 crore, and so on.
const INDIAN_TYPES: ValueType[] = ["int", "heat", "money", "decimal"];
const INDIAN_SIZES = [1e5, 1e7, 1e9, 1e11, 1e13];
const indianSize = (n: number, type: ValueType) => {
  const shown = Number(Math.abs(n).toFixed(DECIMALS[type]!.length ? 2 : 0));
  return INDIAN_SIZES.filter((from) => shown >= from).length;
};

// The styles by number: the order of <cellXfs> below.
const STYLE = { plain: 0, title: 1, head: 2, headRight: 3, note: 4 } as const;
const TYPE_ORDER: ValueType[] = [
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
];
const styleOf = (t: ValueType, total: boolean, size = 0) =>
  size === 0
    ? 5 + TYPE_ORDER.indexOf(t) * 2 + (total ? 1 : 0)
    : 5 +
      TYPE_ORDER.length * 2 +
      (INDIAN_TYPES.indexOf(t) * INDIAN_SIZES.length + size - 1) * 2 +
      (total ? 1 : 0);

function stylesXml(rs: RegionalSettings): string {
  const date = DATE_CODES[rs.dateFormat] ?? DATE_CODES["D MMM YYYY"];
  const time = rs.timeFormat === "24h" ? "hh:mm" : "h:mm AM/PM";
  const codes: Partial<Record<ValueType, string>> = {
    int: "#,##0",
    heat: "#,##0",
    decimal: "#,##0.##",
    money: "#,##0.00",
    percent: '0.0"%"',
    date,
    datetime: `${date} ${time}`,
    month: "mmm yyyy",
    duration: "[h]:mm",
  };
  const ids = TYPE_ORDER.map((t, i) => (codes[t] ? 164 + i : 0));
  const fmts = TYPE_ORDER.flatMap((t, i) =>
    codes[t] ? [`<numFmt numFmtId="${164 + i}" formatCode="${xml(codes[t])}"/>`] : [],
  );
  const indian = rs.numberFormat === "indian" ? INDIAN_TYPES : [];
  const indianIds = indian.flatMap((t, i) =>
    INDIAN_SIZES.map((_, k) => {
      const id = 180 + i * INDIAN_SIZES.length + k;
      fmts.push(
        `<numFmt numFmtId="${id}" formatCode="${"##\\,".repeat(k + 2)}##0${DECIMALS[t]}"/>`,
      );
      return id;
    }),
  );
  const cell = [...ids, ...indianIds].flatMap((id, i) =>
    [0, 1].map((total) => {
      const text = TYPE_ORDER[i] === "text";
      return `<xf numFmtId="${id}" fontId="${total ? 1 : 0}" fillId="0" borderId="${total ? 1 : 0}" xfId="0" applyNumberFormat="1" applyFont="1" applyBorder="1" applyAlignment="1"${text ? ' quotePrefix="1"' : ""}><alignment vertical="top"${text ? ' wrapText="1"' : ""}/></xf>`;
    }),
  );
  return `<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<styleSheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main"><numFmts count="${fmts.length}">${fmts.join("")}</numFmts><fonts count="3"><font><sz val="11"/><name val="Calibri"/></font><font><b/><sz val="11"/><name val="Calibri"/></font><font><b/><sz val="14"/><name val="Calibri"/></font></fonts><fills count="3"><fill><patternFill patternType="none"/></fill><fill><patternFill patternType="gray125"/></fill><fill><patternFill patternType="solid"><fgColor rgb="FFEAF4EE"/><bgColor indexed="64"/></patternFill></fill></fills><borders count="2"><border><left/><right/><top/><bottom/><diagonal/></border><border><left/><right/><top style="thin"><color auto="1"/></top><bottom/><diagonal/></border></borders><cellStyleXfs count="1"><xf numFmtId="0" fontId="0" fillId="0" borderId="0"/></cellStyleXfs><cellXfs count="${5 + cell.length}"><xf numFmtId="0" fontId="0" fillId="0" borderId="0" xfId="0" quotePrefix="1"/><xf numFmtId="0" fontId="2" fillId="0" borderId="0" xfId="0" applyFont="1" quotePrefix="1"/><xf numFmtId="0" fontId="1" fillId="2" borderId="0" xfId="0" applyFont="1" applyFill="1" quotePrefix="1"/><xf numFmtId="0" fontId="1" fillId="2" borderId="0" xfId="0" applyFont="1" applyFill="1" applyAlignment="1" quotePrefix="1"><alignment horizontal="right"/></xf><xf numFmtId="0" fontId="0" fillId="0" borderId="0" xfId="0" quotePrefix="1"/>${cell.join("")}</cellXfs><cellStyles count="1"><cellStyle name="Normal" xfId="0" builtinId="0"/></cellStyles></styleSheet>`;
}

const DAY0 = Date.UTC(1899, 11, 30);
/** A date or moment as a spreadsheet counts it, in the company's time zone. */
function serial(v: Cell, type: ValueType, wall: (d: Date) => number): number | null {
  if (type === "month") {
    const m = /^(\d{4})-(\d{2})$/.exec(String(v));
    return m ? (Date.UTC(Number(m[1]), Number(m[2]) - 1, 1) - DAY0) / 86_400_000 : null;
  }
  if (type === "date") {
    const at = Date.parse(`${String(v)}T00:00:00Z`);
    return Number.isNaN(at) ? null : (at - DAY0) / 86_400_000;
  }
  const d = new Date(String(v));
  // To the minute, as shown.
  return Number.isNaN(d.getTime()) ? null : Math.floor((wall(d) - DAY0) / 60_000) / 1440;
}
/**
 * Sheet names: at most 31 letters, no : \ / ? * [ ], no ' at either end, not "History" (Excel keeps
 * that one for itself), each one once whatever its capitals.
 */
export function sheetName(wanted: string, used: Set<string>): string {
  const base =
    wanted
      .replace(/[:\\/?*[\]]/g, " ")
      .replace(/\s+/g, " ")
      .replace(/^['\s]+/, "")
      .slice(0, 27)
      .replace(/['\s]+$/, "") || "Sheet";
  let name = base.toLowerCase() === "history" ? `${base} 1` : base;
  for (let i = 2; used.has(name.toLowerCase()); i++) name = `${base} ${i}`;
  used.add(name.toLowerCase());
  return name;
}

/** Writes the file and says how many rows it holds. */
export async function writeXlsx(
  doc: FileDocument,
  f: Formats,
  sink: Sink,
  perSheet = MAX_SHEET_ROWS,
): Promise<number> {
  const rs = f.settings;
  const wall = wallClock(rs.timeZone);
  const zip = new ZipWriter(sink);
  const used = new Set<string>();
  const sheets: string[] = [];
  let rows = 0;

  const textCell = (at: string, s: string, style: number) =>
    s === ""
      ? `<c r="${at}" s="${style}"/>`
      : `<c r="${at}" s="${style}" t="inlineStr"><is><t xml:space="preserve">${xml(s)}</t></is></c>`;
  const cell = (v: Cell, wanted: ValueType, at: string, total: boolean) => {
    // A whole number of points stands as "12": the format for parts of a point would show "12.".
    const type =
      wanted === "decimal" && Number.isInteger(Number((toNumber(v) ?? 0).toFixed(2)))
        ? "int"
        : wanted;
    const style = styleOf(type, total);
    if (v === null || v === "") return total ? `<c r="${at}" s="${style}"/>` : "";
    if (type !== "text") {
      const n =
        type === "duration"
          ? (toNumber(v) ?? 0) / 86_400
          : isNumeric(type)
            ? toNumber(v)
            : serial(v, type, wall);
      if (n !== null) {
        const size =
          rs.numberFormat === "indian" && INDIAN_TYPES.includes(type) ? indianSize(n, type) : 0;
        return `<c r="${at}" s="${styleOf(type, total, size)}"><v>${n}</v></c>`;
      }
    }
    return textCell(at, String(v), styleOf("text", total));
  };

  const writeSection = async (s: FileSection) => {
    const names = s.columns.map((_, i) => columnName(i));
    const it = (
      Symbol.asyncIterator in s.rows ? s.rows[Symbol.asyncIterator]() : s.rows[Symbol.iterator]()
    ) as AsyncIterator<Cell[][]>;
    let piece: Cell[][] = [];
    let from = 0;
    let ended = false;
    const more = async () => {
      while (!ended && from >= piece.length) {
        const n = await it.next();
        ended = n.done === true;
        piece = n.done ? [] : n.value;
        from = 0;
      }
      return !ended;
    };
    do {
      const label = sheetName(s.heading ?? doc.title, used);
      sheets.push(label);
      await zip.add(`xl/worksheets/sheet${sheets.length}.xml`, async (out) => {
        let r = 0;
        let xmlHead = "";
        const lineRow = (text: string, style: number) => {
          r += 1;
          xmlHead += `<row r="${r}">${textCell(`A${r}`, text, style)}</row>`;
        };
        lineRow(doc.company, STYLE.title);
        lineRow(s.heading ? `${doc.title}: ${s.heading}` : doc.title, STYLE.title);
        for (const l of doc.lines) lineRow(l, STYLE.note);
        lineRow(doc.note, STYLE.note);
        r += 2;
        const top = r;
        xmlHead += `<row r="${r}">${s.columns.map((c, i) => textCell(`${names[i]}${r}`, c.label, isNumeric(c.type) ? STYLE.headRight : STYLE.head)).join("")}</row>`;
        const width = (t: ValueType) =>
          t === "text" ? 24 : t === "datetime" ? 21 : t === "money" ? 16 : 14;
        await out(
          `<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\n<worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main"><sheetViews><sheetView workbookViewId="0"><pane ySplit="${top}" topLeftCell="A${top + 1}" activePane="bottomLeft" state="frozen"/></sheetView></sheetViews><cols>${s.columns.map((c, i) => `<col min="${i + 1}" max="${i + 1}" width="${width(c.type)}" customWidth="1"/>`).join("")}</cols><sheetData>${xmlHead}`,
        );
        let here = 0;
        while (here < perSheet && (await more())) {
          const take = piece.slice(from, from + perSheet - here);
          let text = "";
          for (const row of take) {
            r += 1;
            text += `<row r="${r}">${s.columns.map((c, i) => cell(row[i] ?? null, c.type, `${names[i]}${r}`, false)).join("")}</row>`;
          }
          from += take.length;
          here += take.length;
          rows += take.length;
          await out(text);
        }
        let foot = "";
        if (!(await more())) {
          if (s.totals && s.count > 0) {
            r += 1;
            foot += `<row r="${r}">${s.columns
              .map((c, i) => {
                const at = `${names[i]}${r}`;
                const v = s.totals![i] ?? null;
                return i === 0 && (v === null || v === "")
                  ? textCell(at, doc.words.total, styleOf("text", true))
                  : cell(v, c.type, at, true);
              })
              .join("")}</row>`;
          }
          r += 1;
          const under = footOf(s, doc.words);
          if (under) foot += `<row r="${r}">${textCell(`A${r}`, under, STYLE.note)}</row>`;
        }
        await out(`${foot}</sheetData></worksheet>`);
      });
    } while (await more());
  };
  for (const s of doc.sections) await writeSection(s);

  const part = (name: string, text: string) =>
    zip.add(name, (out) => out(`<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\n${text}`));
  await zip.add("xl/styles.xml", (out) => out(stylesXml(rs)));
  await part(
    "xl/workbook.xml",
    `<workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships"><sheets>${sheets.map((n, i) => `<sheet name="${xml(n)}" sheetId="${i + 1}" r:id="rId${i + 1}"/>`).join("")}</sheets></workbook>`,
  );
  const rel = "http://schemas.openxmlformats.org/officeDocument/2006/relationships";
  await part(
    "xl/_rels/workbook.xml.rels",
    `<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">${sheets.map((_, i) => `<Relationship Id="rId${i + 1}" Type="${rel}/worksheet" Target="worksheets/sheet${i + 1}.xml"/>`).join("")}<Relationship Id="rId${sheets.length + 1}" Type="${rel}/styles" Target="styles.xml"/></Relationships>`,
  );
  await part(
    "_rels/.rels",
    `<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="${rel}/officeDocument" Target="xl/workbook.xml"/></Relationships>`,
  );
  const ct = "application/vnd.openxmlformats-officedocument.spreadsheetml";
  await part(
    "[Content_Types].xml",
    `<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types"><Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/><Default Extension="xml" ContentType="application/xml"/><Override PartName="/xl/workbook.xml" ContentType="${ct}.sheet.main+xml"/><Override PartName="/xl/styles.xml" ContentType="${ct}.styles+xml"/>${sheets.map((_, i) => `<Override PartName="/xl/worksheets/sheet${i + 1}.xml" ContentType="${ct}.worksheet+xml"/>`).join("")}</Types>`,
  );
  await zip.end();
  return rows;
}
