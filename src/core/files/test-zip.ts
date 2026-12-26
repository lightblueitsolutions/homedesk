// Test helper: builds a small zip (an .xlsx is one) so the readers are tested on real bytes.
import { deflateRawSync } from "node:zlib";

export function makeZip(files: Record<string, string>, deflate = true): ArrayBuffer {
  const parts: Buffer[] = [];
  const central: Buffer[] = [];
  let at = 0;
  for (const [name, text] of Object.entries(files)) {
    const raw = Buffer.from(text, "utf8");
    const data = deflate ? deflateRawSync(raw) : raw;
    const n = Buffer.from(name, "utf8");
    const local = Buffer.alloc(30);
    local.writeUInt32LE(0x04034b50, 0);
    local.writeUInt16LE(deflate ? 8 : 0, 8);
    local.writeUInt32LE(data.length, 18);
    local.writeUInt32LE(raw.length, 22);
    local.writeUInt16LE(n.length, 26);
    const head = Buffer.alloc(46);
    head.writeUInt32LE(0x02014b50, 0);
    head.writeUInt16LE(deflate ? 8 : 0, 10);
    head.writeUInt32LE(data.length, 20);
    head.writeUInt32LE(raw.length, 24);
    head.writeUInt16LE(n.length, 28);
    head.writeUInt32LE(at, 42);
    parts.push(local, n, data);
    central.push(head, n);
    at += local.length + n.length + data.length;
  }
  const dir = Buffer.concat(central);
  const end = Buffer.alloc(22);
  end.writeUInt32LE(0x06054b50, 0);
  end.writeUInt16LE(Object.keys(files).length, 10);
  end.writeUInt32LE(dir.length, 12);
  end.writeUInt32LE(at, 16);
  const all = Buffer.concat([...parts, dir, end]);
  return all.buffer.slice(all.byteOffset, all.byteOffset + all.byteLength) as ArrayBuffer;
}

const REL = "http://schemas.openxmlformats.org/officeDocument/2006/relationships";

/** An .xlsx with the given sheets: each is the inside of <sheetData>. */
export function makeXlsx(
  sheets: Array<{ name: string; data: string; hidden?: boolean }>,
  opts: { shared?: string[]; styles?: string; date1904?: boolean; prefix?: string } = {},
): ArrayBuffer {
  const p = opts.prefix ? `${opts.prefix}:` : "";
  return makeZip({
    "xl/workbook.xml": `<${p}workbook xmlns:r="${REL}"><${p}workbookPr${opts.date1904 ? ' date1904="1"' : ""}/><${p}sheets>${sheets
      .map(
        (s, i) =>
          `<${p}sheet name="${s.name}" sheetId="${i + 1}"${s.hidden ? ' state="hidden"' : ""} r:id="rId${i + 1}"/>`,
      )
      .join("")}</${p}sheets></${p}workbook>`,
    "xl/_rels/workbook.xml.rels": `<Relationships>${sheets
      .map((_, i) => `<Relationship Target="/xl/worksheets/tab${i + 1}.xml" Id="rId${i + 1}"/>`)
      .join("")}</Relationships>`,
    ...(opts.shared
      ? {
          "xl/sharedStrings.xml": `<sst>${opts.shared.map((s) => `<si><t>${s}</t></si>`).join("")}</sst>`,
        }
      : {}),
    ...(opts.styles ? { "xl/styles.xml": opts.styles } : {}),
    ...Object.fromEntries(
      sheets.map((s, i) => [
        `xl/worksheets/tab${i + 1}.xml`,
        `<${p}worksheet><${p}sheetData>${s.data}</${p}sheetData></${p}worksheet>`,
      ]),
    ),
  });
}

export const fileOf = (name: string, content: ArrayBuffer | Uint8Array | string) => {
  const bytes = typeof content === "string" ? new TextEncoder().encode(content) : content;
  const view = ArrayBuffer.isView(bytes) ? bytes : new Uint8Array(bytes);
  // A fresh buffer of the test's own world (jsdom and Node each have their ArrayBuffer).
  const buf = new ArrayBuffer(view.byteLength);
  new Uint8Array(buf).set(view);
  return { name, size: buf.byteLength, arrayBuffer: () => Promise.resolve(buf) };
};
