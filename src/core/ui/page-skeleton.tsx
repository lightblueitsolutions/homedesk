import type { ReactNode } from "react";
import {
  Skeleton,
  SkeletonArea,
  SkeletonList,
  SkeletonTableRows,
  SkeletonText,
  px,
  type Size,
} from "./skeleton";

// The larger shapes, for the loading screens the server draws. They have a file of their own, so that
// no browser file takes them along (DL-6240): import them from here, not from "@/core/ui".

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
