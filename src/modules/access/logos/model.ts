// Square logos (standard 6.1 §2.3 company, §3.3 location; DL-3370..3374). Pure, so it is tested;
// the server action and the image route use it, and the database checks every rule again.

export const LOGO_BUCKET = "logos";
export const LOGO_MAX_BYTES = 512 * 1024;
/** Smallest side, so the logo stays sharp in the menu and on documents. */
export const LOGO_MIN_SIDE = 64;

export type LogoType = "png" | "jpg" | "webp";
export type LogoTarget = "company" | "location";
export type LogoProblem =
  "logo_type" | "logo_size" | "logo_square" | "logo_small" | "logo_unreadable";

const MIME: Record<LogoType, string> = { png: "image/png", jpg: "image/jpeg", webp: "image/webp" };
export const logoMime = (type: LogoType): string => MIME[type];

const PATH =
  /^[0-9a-f-]{36}\/(company|locations\/[0-9a-f-]{36})\/[A-Za-z0-9_-]{8,64}\.(png|jpg|webp)$/;

/** A stored logo's path, as the database's own rule allows it. */
export function isLogoPath(path: string): boolean {
  return PATH.test(path);
}

export function logoPathType(path: string): LogoType | null {
  const m = /\.(png|jpg|webp)$/.exec(path);
  return m ? (m[1] as LogoType) : null;
}

/** A new file name in the logo's own folder (every upload is a new file; nothing is replaced). */
export function newLogoPath(
  tenantId: string,
  target: LogoTarget,
  branchId: string | null,
  type: LogoType,
  random: string,
): string {
  const folder = target === "company" ? "company" : `locations/${branchId}`;
  return `${tenantId}/${folder}/${random}.${type}`;
}

/** The picture's kind and size, read from its first bytes (PNG, JPEG or WebP); null otherwise. */
export function readImageSize(
  b: Uint8Array,
): { type: LogoType; width: number; height: number } | null {
  const at = (i: number): number => b[i] ?? 0;
  const u16be = (i: number) => (at(i) << 8) | at(i + 1);
  const u16le = (i: number) => at(i) | (at(i + 1) << 8);
  const u24le = (i: number) => at(i) | (at(i + 1) << 8) | (at(i + 2) << 16);
  const u32be = (i: number) =>
    ((at(i) << 24) >>> 0) + ((at(i + 1) << 16) | (at(i + 2) << 8) | at(i + 3));
  // PNG: signature, then the IHDR chunk with width and height.
  if (
    b.length >= 24 &&
    at(0) === 0x89 &&
    at(1) === 0x50 &&
    at(2) === 0x4e &&
    at(3) === 0x47 &&
    at(12) === 0x49 &&
    at(13) === 0x48 &&
    at(14) === 0x44 &&
    at(15) === 0x52
  ) {
    return { type: "png", width: u32be(16), height: u32be(20) };
  }
  // JPEG: walk the markers to the first frame header (SOF0..SOF15 except DHT, JPG, DAC).
  if (b.length >= 4 && at(0) === 0xff && at(1) === 0xd8) {
    let i = 2;
    while (i + 9 < b.length) {
      if (at(i) !== 0xff) return null;
      const marker = at(i + 1);
      if (marker === 0xff) {
        i += 1;
        continue;
      }
      const len = u16be(i + 2);
      if (
        marker >= 0xc0 &&
        marker <= 0xcf &&
        marker !== 0xc4 &&
        marker !== 0xc8 &&
        marker !== 0xcc
      ) {
        return { type: "jpg", height: u16be(i + 5), width: u16be(i + 7) };
      }
      if (len < 2) return null;
      i += 2 + len;
    }
    return null;
  }
  // WebP: RIFF....WEBP, then VP8 (lossy), VP8L (lossless) or VP8X (extended).
  if (
    b.length >= 30 &&
    at(0) === 0x52 &&
    at(1) === 0x49 &&
    at(2) === 0x46 &&
    at(3) === 0x46 &&
    at(8) === 0x57 &&
    at(9) === 0x45 &&
    at(10) === 0x42 &&
    at(11) === 0x50
  ) {
    const chunk = String.fromCharCode(at(12), at(13), at(14), at(15));
    if (chunk === "VP8 ") {
      return { type: "webp", width: u16le(26) & 0x3fff, height: u16le(28) & 0x3fff };
    }
    if (chunk === "VP8L") {
      const bits = (at(21) | (at(22) << 8) | (at(23) << 16) | (at(24) << 24)) >>> 0;
      return { type: "webp", width: (bits & 0x3fff) + 1, height: ((bits >>> 14) & 0x3fff) + 1 };
    }
    if (chunk === "VP8X") {
      return { type: "webp", width: u24le(24) + 1, height: u24le(27) + 1 };
    }
  }
  return null;
}

/** Why this file cannot be a logo, or null when it can. */
export function logoProblem(
  bytes: Uint8Array,
): { problem: LogoProblem } | { problem: null; type: LogoType } {
  if (bytes.length === 0) return { problem: "logo_unreadable" };
  if (bytes.length > LOGO_MAX_BYTES) return { problem: "logo_size" };
  const size = readImageSize(bytes);
  if (!size) return { problem: "logo_type" };
  if (size.width !== size.height) return { problem: "logo_square" };
  if (size.width < LOGO_MIN_SIDE) return { problem: "logo_small" };
  return { problem: null, type: size.type };
}

/** The address the screens show a stored logo at (read as the signed-in person). */
export function logoSrc(path: string | null): string | null {
  return path && isLogoPath(path) ? `/api/logo?path=${encodeURIComponent(path)}` : null;
}
