import { font, type TrueType } from "./font";

// Turning text into placed letters. English and other Latin text is measured letter by letter.
// Malayalam, Hindi, Arabic and the other Indian scripts change their letters by what stands next to
// them, and Arabic runs from right to left: HarfBuzz and bidi-js work that out (DL-5843). They are
// loaded only when a text needs them.

/** Which font draws which letters. Anything else is drawn by the Latin font. */
const SCRIPTS: { font: string; script: string; ranges: [number, number][] }[] = [
  {
    font: "NotoSansDevanagari_400Regular",
    script: "Deva",
    ranges: [
      [0x0900, 0x097f],
      [0xa8e0, 0xa8ff],
      [0x1cd0, 0x1cff],
    ],
  },
  { font: "NotoSansBengali_400Regular", script: "Beng", ranges: [[0x0980, 0x09ff]] },
  { font: "NotoSansGurmukhi_400Regular", script: "Guru", ranges: [[0x0a00, 0x0a7f]] },
  { font: "NotoSansGujarati_400Regular", script: "Gujr", ranges: [[0x0a80, 0x0aff]] },
  { font: "NotoSansTamil_400Regular", script: "Taml", ranges: [[0x0b80, 0x0bff]] },
  { font: "NotoSansTelugu_400Regular", script: "Telu", ranges: [[0x0c00, 0x0c7f]] },
  { font: "NotoSansKannada_400Regular", script: "Knda", ranges: [[0x0c80, 0x0cff]] },
  { font: "NotoSansMalayalam_400Regular", script: "Mlym", ranges: [[0x0d00, 0x0d7f]] },
  {
    font: "NotoSansArabic_400Regular",
    script: "Arab",
    ranges: [
      [0x0600, 0x06ff],
      [0x0750, 0x077f],
      [0x0870, 0x08ff],
      [0xfb50, 0xfdff],
      [0xfe70, 0xfefe],
    ],
  },
];
export const LATIN = "NotoSans_400Regular";
export const LATIN_BOLD = "NotoSans_700Bold";

/** Letters drawn with one font, left to right as they stand on the page. */
export interface Run {
  font: string;
  glyphs: number[];
  /** Width of each letter, in thousandths of the size. */
  advances: number[];
  /** Where a letter is moved from the pen, when any is. */
  offsets?: [number, number][];
  width: number;
  /** The text each letter stands for; empty for a letter that belongs to the one before it. */
  texts?: string[];
}
export interface Line {
  runs: Run[];
  width: number;
}
interface Word {
  runs: Run[];
  width: number;
}

const plainCode = (c: number) =>
  (c >= 0x20 && c < 0x300) ||
  (c >= 0x370 && c < 0x590) ||
  (c >= 0x1e00 && c < 0x2000) ||
  (c >= 0x2010 && c < 0x2028) ||
  (c >= 0x2030 && c < 0x2060) ||
  (c >= 0x20a0 && c < 0x2bff);
const RIGHT_TO_LEFT = /[\u0590-\u08FF\uFB1D-\uFDFF\uFE70-\uFEFC]/;

/** Text ready to be drawn: composed letters, no control marks except line ends. */
export function clean(s: string): string {
  return s
    .normalize("NFC")
    .replace(/\r\n?|[\u2028\u2029\u0085]/g, "\n")
    .replace(/\t/g, " ")

    .replace(/[\u0000-\u0009\u000B-\u001F\u007F-\u009F\uFEFF]/g, "");
}

type Harf = typeof import("harfbuzzjs");
type Bidi = ReturnType<typeof import("bidi-js").default>;
let tools: Promise<{ hb: Harf; bidi: Bidi }> | null = null;
const loadTools = () =>
  (tools ??= Promise.all([import("harfbuzzjs"), import("bidi-js")]).then(([hb, b]) => ({
    hb,
    bidi: b.default(),
  })));

export class Typesetter {
  /** Letters used, by font: what the file must carry. */
  readonly used = new Map<string, Map<number, string>>();
  private hb: Harf | null = null;
  private bidi: Bidi | null = null;
  private buffer: InstanceType<Harf["Buffer"]> | null = null;
  private readonly hbFonts = new Map<string, InstanceType<Harf["Font"]>>();
  private words = new Map<string, Word>();

  /** Needed once before the first text that is not plain Latin. */
  async prepare(texts: Iterable<string>): Promise<void> {
    if (this.hb) return;
    for (const s of texts) {
      // As it is drawn: a few plain-looking letters are composed into others.
      if (isPlain(clean(s))) continue;
      const t = await loadTools();
      this.hb = t.hb;
      this.bidi = t.bidi;
      this.buffer = new t.hb.Buffer();
      return;
    }
  }

  private use(name: string, glyph: number, text: string) {
    let m = this.used.get(name);
    if (!m) this.used.set(name, (m = new Map()));
    if (!m.has(glyph) || (m.get(glyph) === "" && text)) m.set(glyph, text);
  }

  private plainRun(s: string, name: string): Run {
    const f = font(name);
    const glyphs: number[] = [];
    const advances: number[] = [];
    let width = 0;
    for (const ch of s) {
      const g = f.glyph(ch.codePointAt(0)!);
      const a = f.advance(g);
      glyphs.push(g);
      advances.push(a);
      width += a;
      this.use(name, g, g === 0 ? "" : ch);
    }
    return { font: name, glyphs, advances, width };
  }

  private shapedRun(s: string, name: string, script: string | null, rtl: boolean): Run {
    const hb = this.hb!;
    const f: TrueType = font(name);
    let hf = this.hbFonts.get(name);
    if (!hf) {
      hf = new hb.Font(new hb.Face(new hb.Blob(f.data)));
      this.hbFonts.set(name, hf);
    }
    const b = this.buffer!;
    b.reset();
    b.addText(s);
    if (script) b.setScript(script);
    b.setDirection(rtl ? hb.Direction.RTL : hb.Direction.LTR);
    b.guessSegmentProperties();
    hb.shape(hf, b);
    const k = 1000 / f.unitsPerEm;
    const run: Run = { font: name, glyphs: [], advances: [], width: 0 };
    const offsets: [number, number][] = [];
    let moved = false;
    const infos = b.getGlyphInfosAndPositions();
    // Where each piece of text that stays together starts, so that it can be read back.
    const starts = [...new Set(infos.map((g) => g.cluster))].sort((x, y) => x - y);
    const ends = new Map(starts.map((at, i) => [at, starts[i + 1] ?? s.length]));
    const texts: string[] = [];
    for (const [i, g] of infos.entries()) {
      const text =
        infos[i - 1]?.cluster === g.cluster ? "" : s.slice(g.cluster, ends.get(g.cluster));
      texts.push(text);
      const a = (g.xAdvance ?? 0) * k;
      run.glyphs.push(g.codepoint);
      run.advances.push(a);
      run.width += a;
      offsets.push([(g.xOffset ?? 0) * k, (g.yOffset ?? 0) * k]);
      moved ||= !!g.xOffset || !!g.yOffset;
      this.use(name, g.codepoint, infos[i + 1]?.cluster === g.cluster ? "" : text);
    }
    run.texts = texts;
    if (moved) run.offsets = offsets;
    return run;
  }

  /** One stretch of text of one direction, cut where the font changes. */
  private runs(s: string, latin: string, rtl: boolean): Run[] {
    const parts: { text: string; font: string; script: string | null }[] = [];
    for (const ch of s) {
      const c = ch.codePointAt(0)!;
      const last = parts[parts.length - 1];
      const own = SCRIPTS.find((x) => x.ranges.some(([a, b]) => c >= a && c <= b));
      // Joiners, marks and the danda belong to the letter before them.
      const joins =
        c === 0x200c || c === 0x200d || /\p{M}/u.test(ch) || c === 0x0964 || c === 0x0965;
      if (
        last &&
        joins &&
        (!own || last.script) &&
        (c === 0x200c || c === 0x200d || font(last.font).glyph(c) !== 0)
      ) {
        last.text += ch;
        continue;
      }
      const name = own?.font ?? latin;
      if (last && last.font === name) last.text += ch;
      else parts.push({ text: ch, font: name, script: own?.script ?? null });
    }
    const out = parts.map((p) =>
      p.script || rtl || !isPlain(p.text)
        ? this.shapedRun(p.text, p.font, p.script, rtl)
        : this.plainRun(p.text, p.font),
    );
    return rtl ? out.reverse() : out;
  }

  private word(s: string, latin: string): Word {
    const key = `${latin === LATIN ? "" : "\u0001"}${s}`;
    let w = this.words.get(key);
    if (!w) {
      const runs = isPlain(s)
        ? [this.plainRun(s, latin)]
        : this.runs(s, latin, RIGHT_TO_LEFT.test(s));
      w = { runs, width: runs.reduce((n, r) => n + r.width, 0) };
      if (this.words.size > 20_000) this.words = new Map();
      this.words.set(key, w);
    }
    return w;
  }

  /** The width of a text on one line, in thousandths of the size. */
  width(s: string, latin = LATIN): number {
    return s === "" ? 0 : this.word(s, latin).width;
  }

  /** The text in lines no wider than `room` (thousandths of the size). Nothing is left out. */
  wrap(raw: string, room: number, latin = LATIN): Line[] {
    const s = clean(raw);
    if (s === "") return [];
    const lines: Line[] = [];
    for (const paragraph of s.split("\n")) {
      if (paragraph.trim() === "") {
        if (lines.length) lines.push({ runs: [], width: 0 });
        continue;
      }
      const rtl = RIGHT_TO_LEFT.test(paragraph);
      const whole = this.width(paragraph, latin);
      if (whole <= room) {
        lines.push(
          rtl ? this.ordered(paragraph, 0, paragraph.length, latin) : this.word(paragraph, latin),
        );
        continue;
      }
      for (const [from, to] of this.breaks(paragraph, room, latin))
        lines.push(
          rtl
            ? this.ordered(paragraph, from, to, latin)
            : this.word(paragraph.slice(from, to), latin),
        );
    }
    return lines;
  }

  /** Where the lines of a paragraph start and end. */
  private breaks(p: string, room: number, latin: string): [number, number][] {
    const out: [number, number][] = [];
    const space = this.width(" ", latin);
    let from = -1;
    let to = 0;
    let width = 0;
    for (const m of p.matchAll(/[^ ]+/g)) {
      const at = m.index;
      const w = this.width(m[0], latin);
      if (from >= 0 && width + space * (at - to) + w <= room) {
        width += space * (at - to) + w;
        to = at + m[0].length;
        continue;
      }
      if (from >= 0) out.push([from, to]);
      from = at;
      to = at + m[0].length;
      width = w;
      if (w <= room) continue;
      // One word wider than the column: cut between letters as a reader sees them.
      let end = at;
      let used = 0;
      for (const g of graphemes(m[0])) {
        const one = this.width(g, latin);
        if (used + one > room && end > from) {
          out.push([from, end]);
          from = end;
          used = 0;
        }
        used += one;
        end += g.length;
      }
      width = used;
    }
    if (from >= 0) out.push([from, to]);
    return out;
  }

  /** A line that holds right-to-left letters, in the order a reader sees it. */
  private ordered(p: string, from: number, to: number, latin: string): Line {
    const bidi = this.bidi!;
    const { levels } = bidi.getEmbeddingLevels(p);
    const parts: { level: number; runs: Run[] }[] = [];
    for (let i = from; i < to;) {
      let j = i + 1;
      while (j < to && levels[j] === levels[i]) j += 1;
      const level = levels[i]!;
      parts.push({ level, runs: this.runs(p.slice(i, j), latin, level % 2 === 1) });
      i = j;
    }
    const top = Math.max(...parts.map((x) => x.level));
    for (let level = top; level >= 1; level--)
      for (let i = 0; i < parts.length; i++) {
        if (parts[i]!.level < level) continue;
        let j = i;
        while (j < parts.length && parts[j]!.level >= level) j += 1;
        parts.splice(i, j - i, ...parts.slice(i, j).reverse());
        i = j;
      }
    const runs = parts.flatMap((x) => x.runs);
    return { runs, width: runs.reduce((n, r) => n + r.width, 0) };
  }
}

export function isPlain(s: string): boolean {
  for (let i = 0; i < s.length; i++)
    if (!plainCode(s.charCodeAt(i)) && s.charCodeAt(i) !== 10) return false;
  return true;
}
let segmenter: Intl.Segmenter | null = null;
function* graphemes(s: string): Iterable<string> {
  if (isPlain(s)) yield* s;
  else
    for (const g of (segmenter ??= new Intl.Segmenter(undefined, {
      granularity: "grapheme",
    })).segment(s))
      yield g.segment;
}
