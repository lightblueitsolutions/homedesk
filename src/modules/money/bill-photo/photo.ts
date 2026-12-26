/**
 * Makes a phone photo of a bill readable: finds the writing, evens out the light, straightens the
 * sheet, turns white-on-dark bars over and wipes table lines. Grey pictures are one byte a pixel,
 * 0 black to 255 white. Every number here was settled on made-up bills (docs/bill-photo-check.md);
 * run those photos again after changing one.
 */

type Grey = Uint8Array;
type Light = { values: Float32Array; width: number; height: number };

const LONGEST_SIDE = 1700;
const WIDEST = 1500;
const CELL = 8;
const INK = 150;

const canvas = (width: number, height: number): HTMLCanvasElement => {
  const c = document.createElement("canvas");
  c.width = width;
  c.height = height;
  return c;
};

const pen = (c: HTMLCanvasElement): CanvasRenderingContext2D => {
  const x = c.getContext("2d", { willReadFrequently: true });
  if (!x) throw new Error("no drawing surface");
  x.imageSmoothingQuality = "high";
  return x;
};

function toGrey(c: HTMLCanvasElement): Grey {
  const { data } = pen(c).getImageData(0, 0, c.width, c.height);
  const grey = new Uint8Array(c.width * c.height);
  for (let i = 0, k = 0; k < grey.length; i += 4, k += 1)
    grey[k] = (data[i]! * 77 + data[i + 1]! * 150 + data[i + 2]! * 29) >> 8;
  return grey;
}

function toCanvas(grey: Grey, width: number, height: number): HTMLCanvasElement {
  const c = canvas(width, height);
  const x = pen(c);
  const image = x.createImageData(width, height);
  for (let i = 0, k = 0; k < grey.length; i += 4, k += 1) {
    image.data[i] = image.data[i + 1] = image.data[i + 2] = grey[k]!;
    image.data[i + 3] = 255;
  }
  x.putImageData(image, 0, 0);
  return c;
}

/** Runs `take` over a window of `reach` cells to each side, along rows and then along columns. */
function sweep(
  from: Float32Array,
  width: number,
  height: number,
  reach: number,
  kind: "highest" | "average",
): Float32Array {
  const pass = (src: Float32Array, isAcross: boolean) => {
    const out = new Float32Array(src.length);
    for (let y = 0; y < height; y += 1)
      for (let x = 0; x < width; x += 1) {
        let v = kind === "average" ? 0 : -1;
        for (let k = -reach; k <= reach; k += 1) {
          const cell = isAcross
            ? src[y * width + Math.min(width - 1, Math.max(0, x + k))]!
            : src[Math.min(height - 1, Math.max(0, y + k)) * width + x]!;
          if (kind === "average") v += cell;
          else if (cell > v) v = cell;
        }
        out[y * width + x] = kind === "average" ? v / (2 * reach + 1) : v;
      }
    return out;
  };
  return pass(pass(from, true), false);
}

/** How bright the paper is around each cell, writing and dark bars ignored. */
function paperLight(grey: Grey, w: number, h: number): Light {
  const width = Math.ceil(w / CELL);
  const height = Math.ceil(h / CELL);
  const sum = new Float32Array(width * height);
  const count = new Uint16Array(width * height);
  const cellOf = (x: number, y: number) => ((y / CELL) | 0) * width + ((x / CELL) | 0);
  for (let y = 0; y < h; y += 1)
    for (let x = 0; x < w; x += 1) {
      const k = cellOf(x, y);
      sum[k]! += grey[y * w + x]!;
      count[k]! += 1;
    }
  const average = sum.map((v, k) => v / count[k]!);
  // The average of the brighter half only, so writing in the cell does not darken it.
  sum.fill(0);
  count.fill(0);
  for (let y = 0; y < h; y += 1)
    for (let x = 0; x < w; x += 1) {
      const k = cellOf(x, y);
      const v = grey[y * w + x]!;
      if (v >= average[k]! - 0.5) {
        sum[k]! += v;
        count[k]! += 1;
      }
    }
  const bright = sum.map((v, k) => v / (count[k]! || 1));
  // Highest nearby, then back in again: fills dark bars without growing past the paper's edge.
  const reach = w > 800 ? 5 : 2;
  const invert = (a: Float32Array) => a.map((v) => 255 - v);
  const grown = sweep(bright, width, height, reach, "highest");
  const shrunk = invert(sweep(invert(grown), width, height, reach - 1, "highest"));
  return { values: sweep(shrunk, width, height, 2, "average"), width, height };
}

/** Even light: the paper becomes white and the writing black, whatever shadow was on the sheet. */
function evenLight(c: HTMLCanvasElement): Grey {
  const w = c.width;
  const h = c.height;
  const grey = toGrey(c);
  const { values, width, height } = paperLight(grey, w, h);
  const out = new Uint8Array(w * h);
  for (let y = 0; y < h; y += 1) {
    const fy = Math.min(height - 1.001, Math.max(0, y / CELL - 0.5));
    const row = fy | 0;
    const ty = fy - row;
    for (let x = 0; x < w; x += 1) {
      const fx = Math.min(width - 1.001, Math.max(0, x / CELL - 0.5));
      const col = fx | 0;
      const tx = fx - col;
      const a = row * width + col;
      const b = Math.min(height - 1, row + 1) * width + col;
      const paper =
        (values[a]! * (1 - tx) + values[a + 1]! * tx) * (1 - ty) +
        (values[b]! * (1 - tx) + values[b + 1]! * tx) * ty;
      const v = (grey[y * w + x]! / Math.max(12, paper) - 0.32) * 490;
      out[y * w + x] = v > 255 ? 255 : v < 0 ? 0 : v;
    }
  }
  // The desk around a dim bill is only grain: wipe what is far darker than the paper.
  const sorted = Float32Array.from(values).sort();
  const desk = sorted[(sorted.length * 0.9) | 0]! * 0.33;
  for (let y = 0; y < h; y += 1)
    for (let x = 0; x < w; x += 1)
      if (values[((y / CELL) | 0) * width + ((x / CELL) | 0)]! < desk) out[y * w + x] = 255;
  if (w > 800) wipeSpecks(out, w, h);
  return out;
}

function wipeSpecks(grey: Grey, w: number, h: number): void {
  const before = grey.slice();
  const around = [-1, 1, -w, w, -w - 1, -w + 1, w - 1, w + 1];
  for (let y = 1; y < h - 1; y += 1)
    for (let i = y * w + 1; i < y * w + w - 1; i += 1) {
      if (before[i]! >= 200) continue;
      let dark = 0;
      for (const step of around) if (before[i + step]! < 200) dark += 1;
      if (dark < 3) grey[i] = 255;
    }
}

/** Where the writing is: the largest group of cells with ink, as edges from 0 to 1. */
function writingBox(
  photo: ImageBitmap,
): [left: number, top: number, right: number, bottom: number] {
  const w = 640;
  const h = Math.max(CELL, Math.round((w * photo.height) / photo.width));
  const small = canvas(w, h);
  pen(small).drawImage(photo, 0, 0, w, h);
  const grey = evenLight(small);
  const width = Math.ceil(w / CELL);
  const height = Math.ceil(h / CELL);
  const ink = new Uint8Array(width * height);
  for (let y = 0; y < h; y += 1)
    for (let x = 0; x < w; x += 1)
      if (grey[y * w + x]! < INK) ink[((y / CELL) | 0) * width + ((x / CELL) | 0)]! += 1;
  // Writing fills a cell in part; a full cell is a shadow or a dark object.
  const isWriting = Array.from(ink, (n) => n >= 4 && n < 52);
  const seen = new Uint8Array(width * height);
  let best = { cells: 0, left: 0, top: 0, right: 0, bottom: 0 };
  for (let start = 0; start < isWriting.length; start += 1) {
    if (seen[start] || !isWriting[start]) continue;
    const queue = [start];
    seen[start] = 1;
    let left = width;
    let top = height;
    let right = 0;
    let bottom = 0;
    for (let k = 0; k < queue.length; k += 1) {
      const x = queue[k]! % width;
      const y = (queue[k]! / width) | 0;
      left = Math.min(left, x);
      right = Math.max(right, x);
      top = Math.min(top, y);
      bottom = Math.max(bottom, y);
      for (let v = Math.max(0, y - 5); v <= Math.min(height - 1, y + 5); v += 1)
        for (let u = Math.max(0, x - 9); u <= Math.min(width - 1, x + 9); u += 1) {
          const cell = v * width + u;
          if (!isWriting[cell] || seen[cell]) continue;
          seen[cell] = 1;
          queue.push(cell);
        }
    }
    if (queue.length > best.cells)
      best = { cells: queue.length, left, top, right: right + 1, bottom: bottom + 1 };
  }
  if (best.cells < 40) return [0, 0, 1, 1];
  return [
    Math.max(0, best.left - 2) / width,
    Math.max(0, best.top - 2) / height,
    Math.min(width, best.right + 2) / width,
    Math.min(height, best.bottom + 2) / height,
  ];
}

/** White writing on a dark bar becomes dark writing on white. */
function turnDarkBars(grey: Grey, w: number, h: number): Grey {
  const DARK = 120;
  const seen = new Uint8Array(w * h);
  const out = grey.slice();
  const queue = new Int32Array(w * h);
  for (let start = 0; start < grey.length; start += 1) {
    if (seen[start] || grey[start]! >= DARK) continue;
    let size = 0;
    const add = (p: number) => {
      if (seen[p] || grey[p]! >= DARK) return;
      seen[p] = 1;
      queue[size] = p;
      size += 1;
    };
    add(start);
    let left = w;
    let top = h;
    let right = 0;
    let bottom = 0;
    for (let k = 0; k < size; k += 1) {
      const p = queue[k]!;
      const x = p % w;
      const y = (p / w) | 0;
      if (x < left) left = x;
      if (x > right) right = x;
      if (y < top) top = y;
      if (y > bottom) bottom = y;
      if (x > 0) add(p - 1);
      if (x < w - 1) add(p + 1);
      if (y > 0) add(p - w);
      if (y < h - 1) add(p + w);
    }
    const wide = right - left + 1;
    const high = bottom - top + 1;
    const isBar =
      wide >= 120 && high >= 22 && high <= 240 && size >= wide * 11 && size >= wide * high * 0.3;
    if (!isBar) continue;
    const from = new Int32Array(high).fill(w);
    const to = new Int32Array(high).fill(-1);
    for (let k = 0; k < size; k += 1) {
      const x = queue[k]! % w;
      const y = ((queue[k]! / w) | 0) - top;
      if (x < from[y]!) from[y] = x;
      if (x > to[y]!) to[y] = x;
    }
    for (let y = 0; y < high; y += 1)
      for (let x = from[y]!; x <= to[y]!; x += 1) {
        const p = (top + y) * w + x;
        out[p] = 255 - grey[p]!;
      }
  }
  return out;
}

/** Table lines confuse the reader: long straight runs of ink are wiped, across and down. */
function wipeLines(c: HTMLCanvasElement): HTMLCanvasElement {
  const w = c.width;
  const h = c.height;
  const grey = turnDarkBars(toGrey(c), w, h);
  const ink = grey.map((v) => (v < INK ? 1 : 0));
  const wipe = new Uint8Array(w * h);
  const runs = (
    lanes: number,
    length: number,
    at: (lane: number, along: number) => number,
    shortest: number,
  ) => {
    for (let lane = 1; lane < lanes - 1; lane += 1) {
      let start = -1;
      for (let k = 0; k <= length; k += 1) {
        const isInk =
          k < length && (ink[at(lane, k)] || ink[at(lane - 1, k)] || ink[at(lane + 1, k)]);
        if (isInk) {
          if (start < 0) start = k;
        } else if (start >= 0) {
          if (k - start >= shortest)
            for (let i = start; i < k; i += 1)
              for (let side = -1; side <= 1; side += 1) wipe[at(lane + side, i)] = 1;
          start = -1;
        }
      }
    }
  };
  runs(h, w, (y, x) => y * w + x, 90);
  runs(w, h, (x, y) => y * w + x, 58);
  for (let i = 0; i < grey.length; i += 1) if (wipe[i]) grey[i] = 255;
  return toCanvas(grey, w, h);
}

/** The lean of the printed lines in degrees: the angle at which rows of ink are sharpest. */
function lean(c: HTMLCanvasElement, from = 0, to = 1, most = 18, step = 1): number | null {
  const w = 500;
  const h = Math.max(1, Math.round((w * c.height) / c.width));
  const small = canvas(w, h);
  const x2d = pen(small);
  x2d.imageSmoothingQuality = "low"; // Crisper rows of ink than a smooth copy gives.
  x2d.drawImage(c, 0, 0, w, h);
  const grey = toGrey(small);
  const xs: number[] = [];
  const ys: number[] = [];
  for (let y = (h * from) | 0; y < h * to; y += 1)
    for (let x = (w * 0.08) | 0; x < w * 0.92; x += 1)
      if (grey[y * w + x]! < 165) {
        xs.push(x);
        ys.push(y);
      }
  if (xs.length < 250) return null;
  const sharpness = (degrees: number) => {
    const slope = Math.tan((degrees * Math.PI) / 180);
    const rows = new Uint32Array(h + w);
    for (let i = 0; i < xs.length; i += 1) {
      const row = Math.round(ys[i]! - xs[i]! * slope + w / 2);
      if (row >= 0 && row < rows.length) rows[row]! += 1;
    }
    let score = 0;
    for (let i = 1; i < rows.length; i += 1) score += (rows[i]! - rows[i - 1]!) ** 2;
    return score;
  };
  let best = 0;
  let bestScore = -1;
  const consider = (degrees: number) => {
    const score = sharpness(degrees);
    if (score > bestScore) {
      bestScore = score;
      best = degrees;
    }
  };
  for (let a = -most; a <= most; a += step) consider(a);
  const rough = best;
  for (let a = rough - 0.8; a < rough + 0.81; a += 0.2) consider(a);
  return best;
}

/** A sheet photographed at an angle leans differently at its top and bottom: each line gets its own. */
function levelLines(c: HTMLCanvasElement): HTMLCanvasElement {
  const w = c.width;
  const h = c.height;
  const top = lean(c, 0, 0.5, 7, 0.5);
  const bottom = lean(c, 0.5, 1, 7, 0.5);
  if (top === null || bottom === null || Math.max(Math.abs(top), Math.abs(bottom)) < 0.5) return c;
  const grey = toGrey(c);
  const out = new Uint8Array(w * h).fill(255);
  const slopeTop = Math.tan((top * Math.PI) / 180);
  const slopeBottom = Math.tan((bottom * Math.PI) / 180);
  for (let y = 0; y < h; y += 1) {
    const part = Math.min(1.25, Math.max(-0.25, (y / h - 0.25) / 0.5));
    const slope = slopeTop + (slopeBottom - slopeTop) * part;
    for (let x = 0; x < w; x += 1) {
      const from = y + (x - w / 2) * slope;
      const row = Math.floor(from);
      const t = from - row;
      if (row >= 0 && row < h - 1)
        out[y * w + x] = grey[row * w + x]! * (1 - t) + grey[(row + 1) * w + x]! * t;
    }
  }
  return toCanvas(out, w, h);
}

function turn(c: HTMLCanvasElement, degrees: number): HTMLCanvasElement {
  const angle = (degrees * Math.PI) / 180;
  const cos = Math.cos(angle);
  const sin = Math.abs(Math.sin(angle));
  const out = canvas(
    Math.round(c.width * cos + c.height * sin),
    Math.round(c.height * cos + c.width * sin),
  );
  const x = pen(out);
  x.fillStyle = "#fff";
  x.fillRect(0, 0, out.width, out.height);
  x.translate(out.width / 2, out.height / 2);
  x.rotate(-angle);
  x.drawImage(c, -c.width / 2, -c.height / 2);
  return out;
}

/** The bill cut out of the photo, straight, black on white. */
export async function readyToRead(photo: Blob): Promise<HTMLCanvasElement> {
  const image = await createImageBitmap(photo, { imageOrientation: "from-image" });
  const [left, top, right, bottom] = writingBox(image);
  const width = (right - left) * image.width;
  const height = (bottom - top) * image.height;
  const scale = Math.min(1, LONGEST_SIDE / Math.max(width, height), WIDEST / width);
  const cut = canvas(Math.round(width * scale), Math.round(height * scale));
  pen(cut).drawImage(
    image,
    left * image.width,
    top * image.height,
    width,
    height,
    0,
    0,
    cut.width,
    cut.height,
  );
  image.close();
  const even = toCanvas(evenLight(cut), cut.width, cut.height);
  const tilt = lean(even) ?? 0;
  return wipeLines(levelLines(Math.abs(tilt) < 0.3 ? even : turn(even, tilt)));
}

/** One small part of a prepared bill, enlarged on white, for a second look at a single figure. */
export function enlarge(
  c: HTMLCanvasElement,
  box: { x0: number; y0: number; x1: number; y1: number },
): HTMLCanvasElement {
  const MARGIN = 20;
  const lineHeight = box.y1 - box.y0;
  const pad = lineHeight * 0.4;
  const x0 = Math.max(0, box.x0 - pad);
  const y0 = Math.max(0, box.y0 - pad);
  const width = Math.min(c.width - x0, box.x1 - box.x0 + 2 * pad);
  const height = Math.min(c.height - y0, lineHeight + 2 * pad);
  const scale = Math.min(3, 48 / lineHeight);
  const out = canvas(
    Math.round(width * scale) + 2 * MARGIN,
    Math.round(height * scale) + 2 * MARGIN,
  );
  const x = pen(out);
  x.fillStyle = "#fff";
  x.fillRect(0, 0, out.width, out.height);
  x.drawImage(c, x0, y0, width, height, MARGIN, MARGIN, width * scale, height * scale);
  return out;
}
