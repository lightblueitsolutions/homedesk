import "server-only";

const MAX_SIDE = 8000;

/** What a picture is made of: its frame (one of three kinds), its tables, its scans. */
const PICTURE = new Set([0xc0, 0xc1, 0xc2, 0xc4, 0xda, 0xdb, 0xdd]);

/**
 * Of the notes only two say how to draw the picture: JFIF (E0) and the colour note of Adobe (EE).
 * They are cut to their fixed length, so a small second picture or a text in them goes (DL-6424).
 */
function drawingNote(marker: number, body: Uint8Array): Uint8Array | null {
  const kind = marker === 0xe0 ? "JFIF\0" : marker === 0xee ? "Adobe" : null;
  const length = marker === 0xe0 ? 14 : 12;
  if (!kind || body.length < length || Buffer.from(body.subarray(0, 5)).toString("latin1") !== kind)
    return null;
  const note = Uint8Array.from([0xff, marker, 0, length + 2, ...body.subarray(0, length)]);
  // JFIF ends with the size of its small picture: there is none now.
  if (marker === 0xe0) note.fill(0, 16);
  return note;
}

/**
 * A photo from a stranger, read piece by piece (DL-6420). Returns the same picture without its hidden
 * notes (where and with which phone it was taken, comments, anything behind its end), or null when
 * the bytes are not one whole JPEG picture. The file's own name and type are never believed.
 */
export function cleanJpeg(b: Uint8Array): Uint8Array | null {
  if (b[0] !== 0xff || b[1] !== 0xd8) return null;
  const keep: Uint8Array[] = [b.subarray(0, 2)];
  let i = 2;
  let hasFrame = false;
  let hasScan = false;
  while (i < b.length) {
    if (b[i] !== 0xff) return null;
    while (b[i + 1] === 0xff) i++;
    const marker = b[i + 1];
    if (marker === undefined) return null;
    if (marker === 0xd9) {
      if (!hasFrame || !hasScan) return null;
      keep.push(b.subarray(i, i + 2));
      return Buffer.concat(keep);
    }
    const hi = b[i + 2];
    const lo = b[i + 3];
    const isNote = (marker >= 0xe0 && marker <= 0xef) || marker === 0xfe;
    if ((!isNote && !PICTURE.has(marker)) || hi === undefined || lo === undefined) return null;
    const size = hi * 256 + lo;
    let end = i + 2 + size;
    if (size < 2 || end > b.length) return null;

    // The picture's own measures: baseline, extended or progressive.
    if (marker >= 0xc0 && marker <= 0xc2) {
      const height = (b[i + 5] ?? 0) * 256 + (b[i + 6] ?? 0);
      const width = (b[i + 7] ?? 0) * 256 + (b[i + 8] ?? 0);
      if (hasFrame || size < 11 || !height || !width || height > MAX_SIDE || width > MAX_SIDE)
        return null;
      hasFrame = true;
    }
    if (marker === 0xda) {
      if (!hasFrame) return null;
      hasScan = true;
      // The picture itself runs until the next real mark: FF 00 and the restart marks belong to it.
      while (end < b.length) {
        const next = b[end + 1];
        if (b[end] === 0xff && next !== 0x00 && !(next! >= 0xd0 && next! <= 0xd7)) break;
        end += b[end] === 0xff ? 2 : 1;
      }
    }
    const part = isNote ? drawingNote(marker, b.subarray(i + 4, end)) : b.subarray(i, end);
    if (part) keep.push(part);
    i = end;
  }
  return null;
}
