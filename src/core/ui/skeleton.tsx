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

type Size = number | string;
const px = (v: Size | undefined) => (typeof v === "number" ? `${v}px` : v);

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

/** A card: optional title line, then a few lines or a block of a fixed height. */
export function SkeletonCard({
  height,
  lines = 3,
  title = true,
}: {
  height?: Size;
  lines?: number;
  title?: boolean;
}) {
  return (
    <div
      className="hd-skel-card"
      aria-hidden="true"
      style={height ? { minHeight: px(height) } : undefined}
    >
      {title ? <Skeleton height={18} width="45%" /> : null}
      {lines > 0 ? <SkeletonText lines={lines} /> : null}
    </div>
  );
}

/** A number tile (dashboards, money overview). */
export function SkeletonTile() {
  return (
    <div className="hd-skel-card hd-skel-tile" aria-hidden="true">
      <Skeleton height={12} width="50%" />
      <Skeleton height={28} width="70%" />
    </div>
  );
}

/** A chart: a fixed-height box with a few bars, so the real chart lands in the same space. */
export function SkeletonChart({ height = 220 }: { height?: number }) {
  const bars = [55, 80, 40, 95, 65, 75, 50];
  return (
    <div className="hd-skel-card hd-skel-chart" aria-hidden="true" style={{ height }}>
      {bars.map((h, i) => (
        <Skeleton key={i} height={`${h}%`} className="hd-skel-chart__bar" />
      ))}
    </div>
  );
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

/** A whole table that is still loading: same frame and header height as the real one. */
export function SkeletonTable({
  columns = 5,
  rows = 8,
  dense = false,
}: {
  columns?: Array<string | undefined> | number;
  rows?: number;
  dense?: boolean;
}) {
  const count = typeof columns === "number" ? columns : columns.length;
  return (
    <div className="hd-table-wrap" aria-hidden="true">
      <table className={`hd-table${dense ? " hd-table--dense" : ""}`}>
        <thead>
          <tr>
            {Array.from({ length: count }, (_, i) => (
              <th key={i}>
                <Skeleton height={10} width="60%" />
              </th>
            ))}
          </tr>
        </thead>
        <tbody>
          <SkeletonTableRows columns={columns} rows={rows} dense={dense} />
        </tbody>
      </table>
    </div>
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

/** A form: label and box pairs, then the Save button's place. */
export function SkeletonForm({ fields = 5 }: { fields?: number }) {
  return (
    <div className="hd-skel-form" aria-hidden="true">
      {Array.from({ length: fields }, (_, i) => (
        <span key={i} className="hd-skel-form__field">
          <Skeleton height={12} width={i % 2 ? 90 : 130} />
          <Skeleton height={40} width="100%" radius={10} />
        </span>
      ))}
      <Skeleton height={40} width={120} radius={10} />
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

/** The shapes a whole screen can have while it loads. Pick the one that matches the screen. */
export type PageShape =
  "page" | "dashboard" | "table" | "list" | "board" | "detail" | "form" | "settings" | "phone";

function TitleBar({ actions = 1 }: { actions?: number }) {
  return (
    <div className="hd-skel-page__title" aria-hidden="true">
      <Skeleton height={28} width="min(280px, 60%)" />
      <span className="hd-skel-page__actions">
        {Array.from({ length: actions }, (_, i) => (
          <Skeleton key={i} height={36} width={104} radius={10} className="hd-skel--fixed" />
        ))}
      </span>
    </div>
  );
}

function FilterBar() {
  return (
    <div className="hd-skel-page__filters" aria-hidden="true">
      <Skeleton height={36} width="min(320px, 100%)" radius={10} />
      <Skeleton height={36} width={120} radius={10} className="hd-skel--fixed" />
    </div>
  );
}

/**
 * A whole screen while it loads, in the shape of the real screen (standard 8.1 section 25.1).
 * Used by each area's loading screen (loading.tsx), which Next.js shows on the very first paint.
 */
export function PageSkeleton({
  shape = "page",
  phone = false,
}: {
  shape?: PageShape;
  phone?: boolean;
}) {
  let body: ReactNode;
  switch (shape) {
    case "dashboard":
      body = (
        <>
          <TitleBar />
          <div className="hd-skel-page__tiles">
            <SkeletonTile />
            <SkeletonTile />
            <SkeletonTile />
            <SkeletonTile />
          </div>
          <div className="hd-skel-page__two">
            <SkeletonChart />
            <SkeletonChart />
          </div>
        </>
      );
      break;
    case "table":
      body = (
        <>
          <TitleBar />
          <FilterBar />
          <SkeletonTable columns={5} rows={8} />
        </>
      );
      break;
    case "list":
      body = (
        <>
          <TitleBar />
          <FilterBar />
          <SkeletonList rows={6} />
        </>
      );
      break;
    case "board":
      body = (
        <>
          <TitleBar actions={2} />
          <div className="hd-skel-page__board">
            {[3, 2, 3, 1].map((n, c) => (
              <div key={c} className="hd-skel-page__column">
                <Skeleton height={14} width="50%" />
                {Array.from({ length: n }, (_, i) => (
                  <SkeletonCard key={i} lines={2} title={false} height={96} />
                ))}
              </div>
            ))}
          </div>
        </>
      );
      break;
    case "detail":
      body = (
        <>
          <TitleBar actions={2} />
          <div className="hd-skel-page__detail">
            <div className="hd-skel-page__stack">
              <SkeletonCard lines={4} />
              <SkeletonCard lines={3} />
            </div>
            <div className="hd-skel-page__stack">
              <SkeletonCard lines={3} />
            </div>
          </div>
        </>
      );
      break;
    case "form":
      body = (
        <>
          <TitleBar actions={0} />
          <div className="hd-skel-card">
            <SkeletonForm />
          </div>
        </>
      );
      break;
    case "settings":
      body = (
        <>
          <TitleBar actions={0} />
          <div className="hd-skel-page__settings">
            <div className="hd-skel-card">
              <SkeletonText lines={7} lineHeight={16} />
            </div>
            <div className="hd-skel-page__stack">
              <SkeletonCard lines={4} />
              <SkeletonCard lines={3} />
            </div>
          </div>
        </>
      );
      break;
    case "phone":
      body = (
        <>
          <Skeleton height={24} width="55%" />
          <SkeletonCard lines={2} height={112} />
          <SkeletonCard lines={2} height={112} />
          <SkeletonCard lines={2} height={112} />
        </>
      );
      break;
    default:
      body = (
        <>
          <TitleBar />
          <div className="hd-skel-page__tiles">
            <SkeletonTile />
            <SkeletonTile />
            <SkeletonTile />
          </div>
          <SkeletonCard lines={5} height={180} />
        </>
      );
  }
  return (
    <SkeletonArea
      className={`hd-skel-page${phone || shape === "phone" ? " hd-skel-page--phone" : ""}`}
    >
      {body}
    </SkeletonArea>
  );
}
