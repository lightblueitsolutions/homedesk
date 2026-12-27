import { deflateSync } from "node:zlib";
import type { Formats } from "@/core/regional/bound";
import {
  cellText,
  footOf,
  isNumeric,
  type Cell,
  type FileColumn,
  type FileDocument,
  type FileSection,
  type Sink,
} from "../document";
import { font } from "./font";
import { clean, LATIN, LATIN_BOLD, Typesetter, type Line } from "./text";

// The PDF file. Pages are sent as they fill, so a long report never sits in memory; the letters used
// and the number of pages are only known at the end, and that is where they are written (DL-5843).
// Text is never cut: a long note goes on below, on the next page if it must. An amount or a day is
// never broken in two: it is drawn smaller instead, because half an amount reads as another amount.

const MARGIN = 28;
const GAP = 6;
const PAPER: [number, number][] = [
  [595.28, 841.89], // A4 upright
  [841.89, 595.28], // A4 on its side
  [1190.55, 841.89], // A3 on its side
];
const LEAD = 1.35;
const GREY = "0.35 g";
const LINE = "0.85 G";

const n = (v: number) => String(Math.round(v * 100) / 100);
const hex16 = (s: string) => {
  let out = "";
  for (let i = 0; i < s.length; i++) out += s.charCodeAt(i).toString(16).padStart(4, "0");
  return out.toUpperCase();
};

interface Plan {
  page: [number, number];
  size: number;
  /** Width of each column, in points, without the gap. */
  widths: number[];
}

/** Writes the file and says how many rows it holds. */
export async function writePdf(doc: FileDocument, f: Formats, sink: Sink): Promise<number> {
  const set = new Typesetter();
  const w = doc.words;
  let rows = 0;

  // ---- objects and their places in the file
  const at: number[] = [0];
  let length = 0;
  const send = async (b: Buffer) => {
    length += b.length;
    await sink(b);
  };
  const reserve = () => at.push(0) - 1;
  const write = async (id: number, body: string | [string, Buffer]) => {
    at[id] = length;
    const [dict, stream] = typeof body === "string" ? [body, null] : body;
    await send(
      stream
        ? Buffer.concat([
            Buffer.from(`${id} 0 obj\n${dict}\nstream\n`, "latin1"),
            stream,
            Buffer.from("\nendstream\nendobj\n", "latin1"),
          ])
        : Buffer.from(`${id} 0 obj\n${dict}\nendobj\n`, "latin1"),
    );
  };
  const packed = (dict: string, text: string | Buffer): [string, Buffer] => {
    const body = deflateSync(typeof text === "string" ? Buffer.from(text, "latin1") : text);
    return [`<< ${dict} /Filter /FlateDecode /Length ${body.length} >>`, body];
  };
  await send(Buffer.from("%PDF-1.7\n%\u00e2\u00e3\u00cf\u00d3\n", "latin1"));
  const catalog = reserve();
  const tree = reserve();
  const resources = reserve();
  const total = reserve();
  const pageIds: number[] = [];
  const fontNames = [LATIN, LATIN_BOLD];
  const fontKey = (name: string) => {
    let i = fontNames.indexOf(name);
    if (i < 0) i = fontNames.push(name) - 1;
    return `F${i}`;
  };

  // ---- drawing
  let page: [number, number] = PAPER[0]!;
  let ink: string[] = [];
  let y = 0;
  const drawLine = (line: Line, x: number, base: number, size: number) => {
    if (!line.runs.length) return;
    let out = `BT ${n(x)} ${n(base)} Td`;
    for (const r of line.runs) {
      const f0 = font(r.font);
      out += ` /${fontKey(r.font)} ${n(size)} Tf`;
      if (!r.texts) {
        out += ` <${r.glyphs
          .map((g) => g.toString(16).padStart(4, "0"))
          .join("")
          .toUpperCase()}> Tj`;
      } else {
        // Letters that move: the pen goes there, the letter is drawn, and the pen comes back.
        let rise = 0;
        let list = "";
        let back = 0;
        const flush = () => {
          if (list) out += ` [${list}] TJ`;
          list = "";
        };
        const own = set.used.get(r.font)!;
        let marked = false;
        r.glyphs.forEach((g, i) => {
          if (r.texts![i]) {
            // The font's own table tells one text for each letter; any other is written beside it.
            const alone = !!r.texts![i + 1] || i + 1 === r.glyphs.length;
            const said = alone && own.get(g) === r.texts![i];
            if (marked || !said) flush();
            if (marked) out += " EMC";
            marked = !said;
            if (marked) out += ` /Span <</ActualText <FEFF${hex16(r.texts![i]!)}>>> BDC`;
          }
          const [dx, dy] = r.offsets?.[i] ?? [0, 0];
          if (dy !== rise) {
            flush();
            rise = dy;
            out += ` ${n((dy * size) / 1000)} Ts`;
          }
          const before = back + dx;
          if (Math.abs(before) > 0.01) list += n(-before);
          list += `<${g.toString(16).padStart(4, "0").toUpperCase()}>`;
          back = r.advances[i]! - f0.advance(g) - dx;
        });
        if (Math.abs(back) > 0.01) list += n(-back);
        flush();
        if (marked) out += " EMC";
        if (rise) out += " 0 Ts";
      }
    }
    ink.push(`${out} ET`);
  };
  const one = (s: string, latin: string): Line =>
    set.wrap(s, Infinity, latin)[0] ?? { runs: [], width: 0 };
  const rule = (at0: number, tone = LINE, weight = 0.5) =>
    ink.push(`${tone} ${weight} w ${MARGIN} ${n(at0)} m ${n(page[0] - MARGIN)} ${n(at0)} l S`);

  const finishPage = async () => {
    const label = one(w.pageOf(pageIds.length + 1), LATIN);
    const base = MARGIN - 12;
    ink.push(GREY);
    drawLine(label, MARGIN, base, 7);
    ink.push(`q 1 0 0 1 ${n(MARGIN + (label.width * 7) / 1000 + 2)} ${n(base)} cm /Total Do Q`);
    const right = one(`${doc.company} · ${doc.title}`, LATIN);
    const room = page[0] - MARGIN * 2 - 110;
    const size = Math.min(7, (room * 1000) / Math.max(1, right.width));
    drawLine(right, page[0] - MARGIN - (right.width * size) / 1000, base, size);
    const content = reserve();
    const id = reserve();
    await write(content, packed("", ink.join("\n")));
    await write(
      id,
      `<< /Type /Page /Parent ${tree} 0 R /MediaBox [0 0 ${n(page[0])} ${n(page[1])}] /Resources ${resources} 0 R /Contents ${content} 0 R >>`,
    );
    pageIds.push(id);
    ink = [];
  };
  const startPage = (size: [number, number]) => {
    page = size;
    y = page[1] - MARGIN;
  };

  /** Lines of text across the page, going on to the next page when this one is full. */
  const block = async (s: string, size: number, latin = LATIN, tone = "0 g") => {
    await set.prepare([s]);
    for (const line of set.wrap(s, ((page[0] - MARGIN * 2) * 1000) / size, latin)) {
      if (y - size * LEAD < MARGIN + 8) {
        await finishPage();
        startPage(page);
      }
      y -= size * LEAD;
      ink.push(tone);
      drawLine(line, MARGIN, y + size * 0.3, size);
    }
  };

  // ---- one table
  const section = async (s: FileSection, first: boolean) => {
    const it = (
      Symbol.asyncIterator in s.rows ? s.rows[Symbol.asyncIterator]() : s.rows[Symbol.iterator]()
    ) as AsyncIterator<Cell[][]>;
    const show = (row: Cell[]) => s.columns.map((c, i) => cellText(row[i] ?? null, c.type, f, w));
    const next = async (): Promise<string[][] | null> => {
      const p = await it.next();
      if (p.done) return null;
      const out = p.value.map(show);
      await set.prepare(texts(out));
      return out;
    };
    let piece = await next();
    const heads = s.columns.map((c) => c.label);
    const totals = s.totals && s.count > 0 ? show(s.totals) : null;
    if (totals && !totals[0]) totals[0] = w.total;
    await set.prepare([...heads, ...(totals ?? []), footOf(s, w)]);
    const plan = planColumns(set, s.columns, heads, totals, piece ?? []);

    if (first) {
      startPage(plan.page);
      await block(doc.company, 14, LATIN_BOLD);
      await block(doc.title, 12, LATIN_BOLD);
      y -= 2;
      for (const l of doc.lines) await block(l, 8, LATIN, GREY);
      await block(doc.note, 8, LATIN, GREY);
      y -= 8;
    } else if (plan.page[0] !== page[0] || plan.page[1] !== page[1]) {
      await finishPage();
      startPage(plan.page);
    } else y -= 14;

    const { size, widths } = plan;
    const lead = size * LEAD;
    const pad = size * 0.35;
    const lefts: number[] = [];
    widths.reduce((x, width) => (lefts.push(x), x + width + GAP), MARGIN);
    const bottom = MARGIN + 6;

    const layout = (cells: string[], latin: string, header = false) =>
      cells.map((text, i): { lines: Line[]; size: number } => {
        const type = s.columns[i]!.type;
        const room = (widths[i]! * 1000) / size;
        if (type === "text" || header) return { lines: set.wrap(text, room, latin), size };
        const line = one(text, latin);
        return {
          lines: line.runs.length ? [line] : [],
          size: line.width > room ? (widths[i]! * 1000) / line.width : size,
        };
      });
    const drawCells = (cells: { lines: Line[]; size: number }[], from: number, count: number) => {
      cells.forEach((c, i) => {
        const right = isNumeric(s.columns[i]!.type);
        for (let k = from; k < Math.min(from + count, c.lines.length); k++) {
          const line = c.lines[k]!;
          const x = right ? lefts[i]! + widths[i]! - (line.width * c.size) / 1000 : lefts[i]!;
          drawLine(line, x, y - pad - (k - from) * lead - size * 0.95, c.size);
        }
      });
    };
    const header = layout(heads, LATIN_BOLD, true);
    const headLines = Math.max(1, ...header.map((c) => c.lines.length));
    const headHeight = headLines * lead + pad * 2;
    const drawHeader = () => {
      ink.push(
        `0.918 0.957 0.933 rg ${MARGIN} ${n(y - headHeight)} ${n(page[0] - MARGIN * 2)} ${n(headHeight)} re f 0 g`,
      );
      drawCells(header, 0, headLines);
      y -= headHeight;
    };
    const turn = async () => {
      await finishPage();
      startPage(plan.page);
      drawHeader();
    };
    const drawRow = async (text: string[], latin = LATIN) => {
      const cells = layout(text, latin);
      const lines = Math.max(1, ...cells.map((c) => c.lines.length));
      const height = lines * lead + pad * 2;
      const fullPage = plan.page[1] - MARGIN - headHeight - bottom;
      // A row that fits on one page is not split.
      if (y - height < bottom && height <= fullPage) await turn();
      for (let from = 0; from < lines;) {
        let fits = Math.floor((y - bottom - pad * 2) / lead);
        if (fits < 1) {
          await turn();
          fits = Math.max(1, Math.floor((y - bottom - pad * 2) / lead));
        }
        const take = Math.min(fits, lines - from);
        ink.push("0 g");
        drawCells(cells, from, take);
        y -= take * lead + pad * 2;
        from += take;
      }
      rule(y);
    };

    if (s.heading) {
      if (y - 11 * LEAD - headHeight - lead * 2 < bottom) {
        await finishPage();
        startPage(plan.page);
      }
      await block(s.heading, 10, LATIN_BOLD);
      y -= 3;
    }
    if (y - headHeight - lead < bottom) {
      await finishPage();
      startPage(plan.page);
    }
    drawHeader();
    for (; piece; piece = await next()) {
      for (const row of piece) await drawRow(row);
      rows += piece.length;
    }
    if (totals) {
      rule(y, "0.3 G", 0.8);
      await drawRow(totals, LATIN_BOLD);
    }
    y -= 3;
    const under = footOf(s, w);
    if (under) await block(under, 8, LATIN, GREY);
  };

  await set.prepare([doc.company, doc.title, doc.note, ...doc.lines]);
  for (const [i, s] of doc.sections.entries()) await section(s, i === 0);
  await finishPage();

  // ---- the end: the page count, the letters, the list of pages
  const count = one(String(pageIds.length), LATIN);
  drawLine(count, 0, 0, 7);
  await write(
    total,
    packed(
      `/Type /XObject /Subtype /Form /BBox [0 -3 60 10] /Resources ${resources} 0 R`,
      `${GREY}\n${ink.join("\n")}`,
    ),
  );
  const fontIds: string[] = [];
  for (const [i, name] of fontNames.entries()) {
    const used = set.used.get(name);
    if (used) fontIds.push(`/F${i} ${await embed(name, used)} 0 R`);
  }
  async function embed(name: string, used: Map<number, string>): Promise<number> {
    const f0 = font(name);
    const k = 1000 / f0.unitsPerEm;
    const glyphs = [...used.keys()].sort((a, b) => a - b);
    // Six letters in front say that the font is a part of the whole one.
    let mark = "";
    let sum = glyphs.reduce((h, g) => (h * 31 + g) >>> 0, 7);
    for (let i = 0; i < 6; i++) {
      mark += String.fromCharCode(65 + (sum % 26));
      sum = Math.floor(sum / 26) + i * 7;
    }
    const base = `${mark}+${name.replace("_400", "-").replace("_700", "-")}`;
    const [file, about, letters, unicode, id] = [
      reserve(),
      reserve(),
      reserve(),
      reserve(),
      reserve(),
    ];
    const program = f0.subset(glyphs);
    await write(file, packed(`/Length1 ${program.length}`, program));
    await write(
      about,
      `<< /Type /FontDescriptor /FontName /${base} /Flags 4 /FontBBox [${f0.bbox.map((v) => Math.round(v * k)).join(" ")}] /ItalicAngle 0 /Ascent ${Math.round(f0.ascent * k)} /Descent ${Math.round(f0.descent * k)} /CapHeight 714 /StemV ${name === LATIN_BOLD ? 140 : 80} /FontFile2 ${file} 0 R >>`,
    );
    await write(
      letters,
      `<< /Type /Font /Subtype /CIDFontType2 /BaseFont /${base} /CIDSystemInfo << /Registry (Adobe) /Ordering (Identity) /Supplement 0 >> /FontDescriptor ${about} 0 R /DW 0 /CIDToGIDMap /Identity /W [${glyphs.map((g) => `${g} [${n(f0.advance(g))}]`).join(" ")}] >>`,
    );
    const known = glyphs.filter((g) => used.get(g));
    let map =
      "/CIDInit /ProcSet findresource begin\n12 dict begin\nbegincmap\n/CIDSystemInfo << /Registry (Adobe) /Ordering (UCS) /Supplement 0 >> def\n/CMapName /Adobe-Identity-UCS def\n/CMapType 2 def\n1 begincodespacerange\n<0000> <FFFF>\nendcodespacerange\n";
    for (let i = 0; i < known.length; i += 100) {
      const part = known.slice(i, i + 100);
      map += `${part.length} beginbfchar\n${part.map((g) => `<${g.toString(16).padStart(4, "0").toUpperCase()}> <${hex16(used.get(g)!)}>`).join("\n")}\nendbfchar\n`;
    }
    map += "endcmap\nCMapName currentdict /CMap defineresource pop\nend\nend";
    await write(unicode, packed("", map));
    await write(
      id,
      `<< /Type /Font /Subtype /Type0 /BaseFont /${base} /Encoding /Identity-H /DescendantFonts [${letters} 0 R] /ToUnicode ${unicode} 0 R >>`,
    );
    return id;
  }
  await write(
    resources,
    `<< /Font << ${fontIds.join(" ")} >> /XObject << /Total ${total} 0 R >> >>`,
  );
  await write(
    tree,
    `<< /Type /Pages /Count ${pageIds.length} /Kids [${pageIds.map((i) => `${i} 0 R`).join(" ")}] >>`,
  );
  await write(
    catalog,
    `<< /Type /Catalog /Pages ${tree} 0 R /ViewerPreferences << /DisplayDocTitle true >> >>`,
  );
  const info = reserve();
  await write(
    info,
    `<< /Title <FEFF${hex16(clean(doc.title))}> /Author <FEFF${hex16(clean(doc.company))}> /Producer (HomeDesk) >>`,
  );
  const xref = length;
  await send(
    Buffer.from(
      `xref\n0 ${at.length}\n0000000000 65535 f \n${at
        .slice(1)
        .map((p) => `${String(p).padStart(10, "0")} 00000 n \n`)
        .join(
          "",
        )}trailer\n<< /Size ${at.length} /Root ${catalog} 0 R /Info ${info} 0 R >>\nstartxref\n${xref}\n%%EOF\n`,
      "latin1",
    ),
  );
  return rows;
}

function* texts(rows: string[][]): Iterable<string> {
  for (const r of rows) yield* r;
}

/** A phone number as people read it, or its last digits behind dots. */
const PHONE = /^[+•*][\d•* ]{6,24}$/;

/** Which paper, which letter size and how wide each column is, from the first rows. */
function planColumns(
  set: Typesetter,
  columns: FileColumn[],
  heads: string[],
  totals: string[] | null,
  rows: string[][],
): Plan {
  const sample = rows.slice(0, 1000);
  const cols = columns.map((c, i) => {
    const text = c.type === "text";
    // What must stay in one piece: the longest word of the heading, a whole amount, day or phone number.
    let least = Math.max(
      0,
      ...clean(heads[i]!)
        .split(/\s+/)
        .map((x) => set.width(x, LATIN_BOLD)),
    );
    const widths: number[] = [];
    for (const r of sample) {
      const s = clean(r[i]!);
      if (s === "") continue;
      if (!text) {
        // Later rows may hold larger amounts than these.
        least = Math.max(least, set.width(s) * (isNumeric(c.type) ? 1.12 : 1.04));
        continue;
      }
      let widest = 0;
      for (const line of s.split("\n")) widest = Math.max(widest, set.width(line));
      widths.push(widest);
      if (s.length <= 200)
        for (const word of PHONE.test(s) ? [s] : s.split(/\s+/))
          least = Math.max(least, Math.min(set.width(word), 11_000));
    }
    if (totals?.[i]) least = Math.max(least, set.width(totals[i], LATIN_BOLD));
    widths.sort((a, b) => a - b);
    const usual = widths[Math.floor(widths.length * 0.98)] ?? 0;
    const wish = Math.max(
      least,
      Math.min(usual, 32_000),
      Math.min(set.width(clean(heads[i]!), LATIN_BOLD), 9_000),
    );
    return { least, wish, text };
  });
  const sum = (key: "least" | "wish") => cols.reduce((a, c) => a + c[key], 0);
  const fit = (page: [number, number], size: number, key: "least" | "wish") =>
    ((page[0] - MARGIN * 2 - GAP * (cols.length - 1)) * 1000) / size >= sum(key);
  const tries: [number, number, "least" | "wish"][] = [
    [0, 8.5, "wish"],
    [1, 8.5, "wish"],
    [1, 7.5, "wish"],
    [1, 8, "least"],
    [1, 7, "least"],
    [2, 8, "least"],
    [2, 7, "least"],
  ];
  const [paper, size] = tries.find(([p, z, key]) => fit(PAPER[p]!, z, key)) ?? [2, 6];
  const page = PAPER[paper]!;
  const room = ((page[0] - MARGIN * 2 - GAP * (cols.length - 1)) * 1000) / size;
  const least = sum("least");
  const wish = sum("wish");
  const widths = cols.map((c) => {
    if (least > room) return (c.least * room) / least;
    if (wish >= room)
      return c.least + ((c.wish - c.least) * (room - least)) / Math.max(1, wish - least);
    // Room to spare goes to the text columns, and to all of them when there is no text.
    const texts0 = cols.filter((x) => x.text).length;
    const extra = room - wish;
    return c.wish + (texts0 ? (c.text ? extra / texts0 : 0) : extra / cols.length);
  });
  return { page, size, widths: widths.map((v) => (v * size) / 1000) };
}
