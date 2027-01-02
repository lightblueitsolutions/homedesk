import type { CSSProperties, ReactNode } from "react";
import { t } from "@/core/i18n";
import "./feel.css";

/**
 * Grey placeholder blocks in the shape of the content that is on its way (standard 8.1 section
 * 25.1). One shared shimmer (`hd-skel`) for every block in the product. No data and no hooks, so
 * a server loading screen can use these and they show on the very first paint.
 *
 * Only the outer wrapper of a loading area is announced ("Loading…"); the blocks themselves are
 * hidden from screen readers.
 */

export type Size = number | string;
export const px = (v: Size | undefined) => (typeof v === "number" ? `${v}px` : v);

/** One grey block. Give it the size of the thing it stands for, so nothing moves when it arrives. */
export function Skeleton({
  width,
  height = 14,
  radius,
  className,
  style,
}: {
  width?: Size;
  height?: Size;
  radius?: Size;
  className?: string;
  style?: CSSProperties;
}) {
  return (
    <span
      aria-hidden="true"
      className={`hd-skel${className ? ` ${className}` : ""}`}
      style={{ width: px(width), height: px(height), borderRadius: px(radius), ...style }}
    />
  );
}

/** Lines of text. The last line is shorter, like a real paragraph. */
export function SkeletonText({
  lines = 3,
  lineHeight = 14,
}: {
  lines?: number;
  lineHeight?: number;
}) {
  return (
    <span className="hd-skel-text" aria-hidden="true">
      {Array.from({ length: lines }, (_, i) => (
        <Skeleton
          key={i}
          height={lineHeight}
          width={i === lines - 1 && lines > 1 ? "60%" : "100%"}
        />
      ))}
    </span>
  );
}

/** A round picture of a person or a logo. */
export function SkeletonAvatar({ size = 36 }: { size?: number }) {
  return <Skeleton width={size} height={size} radius="50%" className="hd-skel--fixed" />;
}

/**
 * Table rows for a table that is still loading. Give the same column widths as the real table, so
 * the columns do not jump. Renders `<tr>`s: put it inside a `<tbody>`.
 */
export function SkeletonTableRows({
  columns,
  rows = 6,
  dense = false,
}: {
  columns: Array<string | undefined> | number;
  rows?: number;
  dense?: boolean;
}) {
  const cols =
    typeof columns === "number" ? Array.from({ length: columns }, () => undefined) : columns;
  return (
    <>
      {Array.from({ length: rows }, (_, r) => (
        <tr key={r} className="hd-skel-row" aria-hidden="true">
          {cols.map((w, c) => (
            <td key={c} style={w ? { width: w } : undefined}>
              <Skeleton height={dense ? 12 : 14} width={c === 0 ? "80%" : r % 2 ? "55%" : "70%"} />
            </td>
          ))}
        </tr>
      ))}
    </>
  );
}

/** Rows of a list (cards on a phone, follow-ups, announcements). */
export function SkeletonList({ rows = 5, avatar = false }: { rows?: number; avatar?: boolean }) {
  return (
    <div className="hd-skel-list" aria-hidden="true">
      {Array.from({ length: rows }, (_, i) => (
        <div key={i} className="hd-skel-list__row">
          {avatar ? <SkeletonAvatar /> : null}
          <span className="hd-skel-list__body">
            <Skeleton height={14} width={i % 2 ? "55%" : "70%"} />
            <Skeleton height={12} width="40%" />
          </span>
        </div>
      ))}
    </div>
  );
}

/**
 * The announced wrapper around a loading area. Screen readers hear "Loading…" once; everything
 * inside is decoration.
 */
export function SkeletonArea({
  children,
  label,
  className,
}: {
  children: ReactNode;
  label?: string;
  className?: string;
}) {
  return (
    <div
      className={`hd-skel-area${className ? ` ${className}` : ""}`}
      role="status"
      aria-live="polite"
    >
      <span className="hd-skel-area__label">{label ?? t("core.feel.loading")}</span>
      {children}
    </div>
  );
}
