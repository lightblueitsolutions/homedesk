import { describe, expect, it, vi } from "vitest";

vi.mock("server-only", () => ({}));
const { cleanJpeg } = await import("./jpeg");

const seg = (marker: number, ...body: number[]) => [
  0xff,
  marker,
  (body.length + 2) >> 8,
  (body.length + 2) & 255,
  ...body,
];
const text = (s: string) => [...Buffer.from(s, "latin1")];
const START = [0xff, 0xd8];
const END = [0xff, 0xd9];
const JFIF = seg(0xe0, ...text("JFIF\0"), 1, 1, 0, 0, 1, 0, 1, 0, 0);
const TABLE = seg(0xdb, 0, ...Array<number>(64).fill(1));
const frame = (w = 40, h = 30) => seg(0xc0, 8, h >> 8, h & 255, w >> 8, w & 255, 1, 1, 0x11, 0);
/** One scan with a stuffed FF 00 and a restart mark inside, as real pictures have. */
const SCAN = [...seg(0xda, 1, 1, 0, 0, 63, 0), 12, 0xff, 0x00, 7, 0xff, 0xd0, 9];
const bytes = (...parts: number[][]) => Uint8Array.from(parts.flat());
const good = bytes(START, JFIF, TABLE, frame(), SCAN, END);

describe("a photo from a stranger (DL-6420)", () => {
  it("keeps a real picture as it is", () => {
    expect([...cleanJpeg(good)!]).toEqual([...good]);
  });

  it("takes out the place, the phone and every other hidden note", () => {
    const place = seg(0xe1, ...text("Exif\0\0GPS 9.98 76.28"));
    const note = seg(0xfe, ...text("made by"));
    const dirty = bytes(START, JFIF, place, note, TABLE, frame(), SCAN, END);
    expect([...cleanJpeg(dirty)!]).toEqual([...good]);
  });

  it("drops anything hidden behind the picture", () => {
    expect([...cleanJpeg(bytes([...good], text("<script>alert(1)</script>")))!]).toEqual([...good]);
  });

  it("keeps a picture that is stored in several passes", () => {
    const passes = bytes(START, frame(), SCAN, seg(0xc4, 0, 1), SCAN, END);
    expect([...cleanJpeg(passes)!]).toEqual([...passes]);
  });

  it("keeps of the two drawing notes only what a picture needs (DL-6424)", () => {
    const thumb = seg(0xe0, ...text("JFIF\0"), 1, 1, 0, 0, 1, 0, 1, 1, 1, ...text("GPS"));
    expect([...cleanJpeg(bytes(START, thumb, TABLE, frame(), SCAN, END))!]).toEqual([...good]);
    const second = seg(0xe0, ...text("JFXX\0"), 0x10, ...text("GPS 9.98 76.28"));
    expect([...cleanJpeg(bytes(START, JFIF, second, TABLE, frame(), SCAN, END))!]).toEqual([
      ...good,
    ]);
    const colour = seg(0xee, ...text("Adobe"), 0, 100, 0, 0, 0, 0, 1);
    const longer = seg(0xee, ...text("Adobe"), 0, 100, 0, 0, 0, 0, 1, ...text("GPS 9.98"));
    const kept = bytes(START, colour, TABLE, frame(), SCAN, END);
    expect([...cleanJpeg(kept)!]).toEqual([...kept]);
    expect([...cleanJpeg(bytes(START, longer, TABLE, frame(), SCAN, END))!]).toEqual([...kept]);
    const other = seg(0xee, ...text("GPS 9.98"));
    expect([...cleanJpeg(bytes(START, JFIF, other, TABLE, frame(), SCAN, END))!]).toEqual([
      ...good,
    ]);
  });

  it("refuses everything that is not a whole picture", () => {
    const bad: Uint8Array[] = [
      bytes([]),
      bytes(text("%PDF-1.7 not a picture")),
      bytes(text("<html><script>1</script></html>")),
      bytes([0x89], text("PNG\r\n")),
      bytes(START, END),
      bytes(START, frame(), END),
      bytes(START, SCAN, END),
      bytes(START, JFIF, TABLE, frame(), SCAN),
      bytes(START, TABLE.slice(0, 20)),
      bytes(START, frame(0, 30), SCAN, END),
      bytes(START, frame(9000, 30), SCAN, END),
      bytes(START, text("junk"), END),
      // A kind of picture no phone makes, a second one behind the first, and marks nobody knows.
      bytes(START, TABLE, seg(0xc9, ...frame().slice(4)), SCAN, END),
      bytes(START, TABLE, frame(), seg(0xc9, ...frame(65535, 65535).slice(4)), SCAN, END),
      bytes(START, TABLE, seg(0xf0, ...text("GPS 9.98")), frame(), SCAN, END),
    ];
    for (const b of bad) expect(cleanJpeg(b)).toBeNull();
  });
});
