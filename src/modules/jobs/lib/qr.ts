import qrcode from "qrcode-generator";

/**
 * The dark squares of a QR code for `text`, as one SVG path (one unit per square), plus the
 * number of squares per side. Made on the server or in the browser; no outside service is used.
 * Medium error correction, so a slightly creased paper slip still scans.
 */
export function qrPath(text: string): { size: number; d: string } {
  const qr = qrcode(0, "M");
  qr.addData(text);
  qr.make();
  const size = qr.getModuleCount();
  const parts: string[] = [];
  for (let row = 0; row < size; row += 1) {
    for (let col = 0; col < size; col += 1) {
      if (qr.isDark(row, col)) parts.push(`M${col} ${row}h1v1h-1z`);
    }
  }
  return { size, d: parts.join("") };
}
