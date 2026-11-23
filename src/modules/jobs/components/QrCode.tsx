import { qrPath } from "../lib/qr";

/** A QR code drawn as plain SVG (prints sharp at any size), with a quiet zone of 4 squares. */
export function QrCode({
  value,
  label,
  size = 112,
}: {
  value: string;
  label: string;
  size?: number;
}) {
  const { size: n, d } = qrPath(value);
  const q = 4;
  return (
    <svg
      role="img"
      aria-label={label}
      width={size}
      height={size}
      viewBox={`${-q} ${-q} ${n + 2 * q} ${n + 2 * q}`}
      shapeRendering="crispEdges"
    >
      <rect x={-q} y={-q} width={n + 2 * q} height={n + 2 * q} fill="#fff" />
      <path d={d} fill="#000" />
    </svg>
  );
}
