import { readFileSync } from "node:fs";
import path from "node:path";

// Reading a TrueType font and cutting it down to the letters a file uses. Letter numbers are kept,
// so a cut-down font needs no translation table (DL-5844). Only the parts a PDF needs are written.

const FONT_DIR = path.join(process.cwd(), "src/modules/reports/files/fonts");

export class TrueType {
  readonly data: Buffer;
  readonly unitsPerEm: number;
  readonly ascent: number;
  readonly descent: number;
  readonly bbox: [number, number, number, number];
  readonly glyphCount: number;
  private readonly tables = new Map<string, { at: number; size: number }>();
  private readonly metrics: number;
  private readonly longLoca: boolean;
  private readonly cmap: (code: number) => number;
  private readonly known = new Map<number, number>();

  constructor(readonly name: string) {
    this.data = readFileSync(path.join(FONT_DIR, `${name}.ttf`));
    const d = this.data;
    for (let i = 0; i < d.readUInt16BE(4); i++) {
      const at = 12 + i * 16;
      this.tables.set(d.toString("latin1", at, at + 4), {
        at: d.readUInt32BE(at + 8),
        size: d.readUInt32BE(at + 12),
      });
    }
    const head = this.at("head");
    this.unitsPerEm = d.readUInt16BE(head + 18);
    this.bbox = [0, 1, 2, 3].map((i) => d.readInt16BE(head + 36 + i * 2)) as typeof this.bbox;
    this.longLoca = d.readInt16BE(head + 50) === 1;
    const hhea = this.at("hhea");
    this.ascent = d.readInt16BE(hhea + 4);
    this.descent = d.readInt16BE(hhea + 6);
    this.metrics = d.readUInt16BE(hhea + 34);
    this.glyphCount = d.readUInt16BE(this.at("maxp") + 4);
    this.cmap = this.readCmap();
  }

  private at(table: string): number {
    const t = this.tables.get(table);
    if (!t) throw new Error(`The font ${this.name} has no ${table} part`);
    return t.at;
  }

  private readCmap(): (code: number) => number {
    const d = this.data;
    const start = this.at("cmap");
    let best = 0;
    let format = 0;
    for (let i = 0; i < d.readUInt16BE(start + 2); i++) {
      const at = start + d.readUInt32BE(start + 4 + i * 8 + 4);
      const f = d.readUInt16BE(at);
      if ((f === 4 || f === 12) && f > format) [best, format] = [at, f];
    }
    if (format === 12) {
      const groups = d.readUInt32BE(best + 12);
      return (code) => {
        let lo = 0;
        let hi = groups - 1;
        while (lo <= hi) {
          const mid = (lo + hi) >> 1;
          const at = best + 16 + mid * 12;
          if (code < d.readUInt32BE(at)) hi = mid - 1;
          else if (code > d.readUInt32BE(at + 4)) lo = mid + 1;
          else return d.readUInt32BE(at + 8) + code - d.readUInt32BE(at);
        }
        return 0;
      };
    }
    const segs = d.readUInt16BE(best + 6) / 2;
    const ends = best + 14;
    const starts = ends + segs * 2 + 2;
    const deltas = starts + segs * 2;
    const ranges = deltas + segs * 2;
    return (code) => {
      if (code > 0xffff) return 0;
      for (let i = 0; i < segs; i++) {
        if (code > d.readUInt16BE(ends + i * 2)) continue;
        const from = d.readUInt16BE(starts + i * 2);
        if (code < from) return 0;
        const range = d.readUInt16BE(ranges + i * 2);
        const delta = d.readUInt16BE(deltas + i * 2);
        if (range === 0) return (code + delta) & 0xffff;
        const g = d.readUInt16BE(ranges + i * 2 + range + (code - from) * 2);
        return g === 0 ? 0 : (g + delta) & 0xffff;
      }
      return 0;
    };
  }

  /** The letter's number in this font, 0 when the font has no such letter. */
  glyph(code: number): number {
    let g = this.known.get(code);
    if (g === undefined) {
      g = this.cmap(code);
      this.known.set(code, g);
    }
    return g;
  }

  /** How far a letter moves the pen, in thousandths of the letter size. */
  advance(glyph: number): number {
    const i = Math.min(glyph, this.metrics - 1);
    return (this.data.readUInt16BE(this.at("hmtx") + i * 4) * 1000) / this.unitsPerEm;
  }

  private outline(glyph: number): Buffer {
    const loca = this.at("loca");
    const read = (i: number) =>
      this.longLoca
        ? this.data.readUInt32BE(loca + i * 4)
        : this.data.readUInt16BE(loca + i * 2) * 2;
    const glyf = this.at("glyf");
    return this.data.subarray(glyf + read(glyph), glyf + read(glyph + 1));
  }

  /** The font with only these letters, and the parts they are built from. */
  subset(wanted: Iterable<number>): Buffer {
    const keep = new Set<number>([0]);
    const queue = [...wanted];
    while (queue.length) {
      const g = queue.pop()!;
      if (keep.has(g) && g !== 0) continue;
      keep.add(g);
      const o = this.outline(g);
      if (o.length < 10 || o.readInt16BE(0) >= 0) continue;
      // Built from other letters: a list of parts, each with its own number.
      for (let at = 10; ;) {
        const flags = o.readUInt16BE(at);
        const part = o.readUInt16BE(at + 2);
        if (!keep.has(part)) queue.push(part);
        at += 4 + (flags & 1 ? 4 : 2);
        if (flags & 8) at += 2;
        else if (flags & 64) at += 4;
        else if (flags & 128) at += 8;
        if (!(flags & 32)) break;
      }
    }
    const count = Math.max(...keep) + 1;
    const loca = Buffer.alloc((count + 1) * 4);
    const hmtx = Buffer.alloc(count * 4);
    const outlines: Uint8Array[] = [];
    const from = this.at("hmtx");
    let at = 0;
    for (let g = 0; g < count; g++) {
      loca.writeUInt32BE(at, g * 4);
      if (g < this.metrics) this.data.copy(hmtx, g * 4, from + g * 4, from + g * 4 + 4);
      else {
        this.data.copy(
          hmtx,
          g * 4,
          from + (this.metrics - 1) * 4,
          from + (this.metrics - 1) * 4 + 2,
        );
        const lsb = from + this.metrics * 4 + (g - this.metrics) * 2;
        this.data.copy(hmtx, g * 4 + 2, lsb, lsb + 2);
      }
      if (!keep.has(g)) continue;
      const o = this.outline(g);
      const padded = Buffer.alloc((o.length + 3) & ~3);
      o.copy(padded);
      outlines.push(padded);
      at += padded.length;
    }
    loca.writeUInt32BE(at, count * 4);
    const copy = (name: string) => {
      const t = this.tables.get(name)!;
      return Buffer.from(this.data.subarray(t.at, t.at + t.size));
    };
    const head = copy("head");
    head.writeInt16BE(1, 50);
    head.writeUInt32BE(0, 8);
    const hhea = copy("hhea");
    hhea.writeUInt16BE(count, 34);
    const maxp = copy("maxp");
    maxp.writeUInt16BE(count, 4);
    const parts: [string, Buffer][] = [
      ["glyf", Buffer.concat(outlines)],
      ["head", head],
      ["hhea", hhea],
      ["hmtx", hmtx],
      ["loca", loca],
      ["maxp", maxp],
    ];
    for (const hints of ["cvt ", "fpgm", "prep"])
      if (this.tables.has(hints)) parts.push([hints, copy(hints)]);
    parts.sort(([a], [b]) => (a < b ? -1 : 1));
    return assemble(parts);
  }
}

const checksum = (b: Buffer) => {
  let sum = 0;
  for (let i = 0; i < b.length; i += 4)
    sum =
      (sum +
        (i + 4 <= b.length
          ? b.readUInt32BE(i)
          : Buffer.concat([b.subarray(i), Buffer.alloc(3)]).readUInt32BE(0))) >>>
      0;
  return sum;
};

function assemble(parts: [string, Buffer][]): Buffer {
  const n = parts.length;
  const power = Math.floor(Math.log2(n));
  const top = Buffer.alloc(12 + n * 16);
  top.writeUInt32BE(0x00010000, 0);
  top.writeUInt16BE(n, 4);
  top.writeUInt16BE(2 ** power * 16, 6);
  top.writeUInt16BE(power, 8);
  top.writeUInt16BE(n * 16 - 2 ** power * 16, 10);
  const out: Uint8Array[] = [top];
  let at = top.length;
  let headAt = 0;
  parts.forEach(([name, body], i) => {
    const row = 12 + i * 16;
    top.write(name, row, "latin1");
    top.writeUInt32BE(checksum(body), row + 4);
    top.writeUInt32BE(at, row + 8);
    top.writeUInt32BE(body.length, row + 12);
    if (name === "head") headAt = at;
    const pad = (4 - (body.length % 4)) % 4;
    out.push(body, Buffer.alloc(pad));
    at += body.length + pad;
  });
  const file = Buffer.concat(out);
  file.writeUInt32BE((0xb1b0afba - checksum(file)) >>> 0, headAt + 8);
  return file;
}

const loaded = new Map<string, TrueType>();
/** A font from the product's own folder, read once for as long as the server runs. */
export function font(name: string): TrueType {
  let f = loaded.get(name);
  if (!f) {
    f = new TrueType(name);
    loaded.set(name, f);
  }
  return f;
}
