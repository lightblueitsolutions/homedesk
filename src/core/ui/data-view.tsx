"use client";

import { memo, useRef, type ReactNode } from "react";
import { t } from "@/core/i18n";
import type { Column } from "./ds/types";
import { SkeletonList, SkeletonTableRows } from "./skeleton";
import "./feel.css";

/**
 * Lists and tables that update only what changed (standard 8.1 sections 25.1 and 25.6).
 *
 * - First load (`rows` is undefined or `loading`): grey rows in the table's own columns.
 * - Refresh (`refreshing`): the old rows stay, slightly dimmed, until the new ones arrive. The
 *   page never empties and the scroll position stays.
 * - Every row has a stable key (`rowKey`, default `row.id`). A row is only redrawn when that row's
 *   data changed, so a filter, a status change or a live update touches only the changed rows.
 * - Rows that appear after the first draw fade in softly.
 *
 * DataTable has the same look and columns as the design system table (same classes, phone stacked
 * cards via data-label), so it is a drop-in replacement with these extra props.
 */

type Key = string | number;
const defaultKey = (row: unknown, i: number): Key => {
  const id = (row as { id?: Key } | null)?.id;
  return id === undefined || id === null ? i : id;
};

export interface LiveTableProps<R> {
  columns: Column<R>[];
  /** undefined while the first load is on its way. */
  rows: R[] | undefined;
  rowKey?: (row: R, index: number) => Key;
  dense?: boolean;
  empty?: ReactNode;
  onRowClick?: (row: R) => void;
  /** First load: show grey rows. Same as rows === undefined. */
  loading?: boolean;
  /** A newer copy is on its way: keep the old rows, dimmed. */
  refreshing?: boolean;
  /** How many grey rows to show on first load. */
  skeletonRows?: number;
  /** Mark a row as selected (highlighted). */
  isSelected?: (row: R) => boolean;
  className?: string;
  /** Accessible name of the table. */
  label?: string;
}

interface RowProps<R> {
  row: R;
  columns: Column<R>[];
  selected: boolean;
  fresh: boolean;
  onRowClick?: (row: R) => void;
}

function RowImpl<R>({ row, columns, selected, fresh, onRowClick }: RowProps<R>) {
  return (
    <tr
      data-selected={selected ? "true" : undefined}
      className={
        [onRowClick ? "hd-table__row--click" : "", fresh ? "hd-live-row--new" : ""]
          .filter(Boolean)
          .join(" ") || undefined
      }
      onClick={onRowClick ? () => onRowClick(row) : undefined}
    >
      {columns.map((c, ci) => (
        <td
          key={c.key}
          className={
            [
              c.numeric ? "hd-table__num" : "",
              c.code ? "hd-table__code" : "",
              ci === 0 && !c.numeric ? "hd-table__primary" : "",
            ]
              .filter(Boolean)
              .join(" ") || undefined
          }
          data-label={typeof c.header === "string" ? c.header : undefined}
          style={c.align ? { textAlign: c.align } : undefined}
        >
          {typeof c.render === "function"
            ? c.render(row)
            : ((row as Record<string, unknown>)[c.key] as ReactNode)}
        </td>
      ))}
    </tr>
  );
}
// Redrawn only when this row's data (or the columns) changed.
const Row = memo(RowImpl) as typeof RowImpl;

/** Remembers which keys were already drawn, so only new rows fade in. */
function useSeen() {
  const seen = useRef<Set<Key> | null>(null);
  return (keys: Key[]) => {
    const first = seen.current === null;
    const before = seen.current ?? new Set<Key>();
    seen.current = new Set(keys);
    return (k: Key) => !first && !before.has(k);
  };
}

export function DataTable<R>({
  columns,
  rows,
  rowKey = defaultKey,
  dense,
  empty,
  onRowClick,
  loading,
  refreshing,
  skeletonRows = 6,
  isSelected,
  className,
  label,
}: LiveTableProps<R>) {
  const first = loading || rows === undefined;
  const keys = first ? [] : rows.map(rowKey);
  const isFresh = useSeen()(keys);
  return (
    <div
      className={["hd-table-wrap", "hd-live", className ?? ""].filter(Boolean).join(" ")}
      data-refreshing={refreshing ? "true" : undefined}
      aria-busy={first || refreshing || undefined}
    >
      <table className={`hd-table${dense ? " hd-table--dense" : ""}`} aria-label={label}>
        <thead>
          <tr>
            {columns.map((c) => (
              <th
                key={c.key}
                style={{ width: c.width, textAlign: c.align || (c.numeric ? "right" : "left") }}
              >
                {c.header}
              </th>
            ))}
          </tr>
        </thead>
        <tbody>
          {first ? (
            <SkeletonTableRows
              columns={columns.map((c) => c.width)}
              rows={skeletonRows}
              dense={dense}
            />
          ) : rows.length ? (
            rows.map((r, i) => (
              <Row
                key={keys[i]}
                row={r}
                columns={columns}
                selected={
                  isSelected ? isSelected(r) : Boolean((r as { selected?: boolean }).selected)
                }
                fresh={isFresh(keys[i]!)}
                onRowClick={onRowClick}
              />
            ))
          ) : (
            <tr>
              <td colSpan={columns.length} className="hd-table__empty">
                {empty ?? t("core.table.empty")}
              </td>
            </tr>
          )}
        </tbody>
      </table>
    </div>
  );
}

export interface DataListProps<R> {
  items: R[] | undefined;
  renderItem: (item: R) => ReactNode;
  itemKey?: (item: R, index: number) => Key;
  loading?: boolean;
  refreshing?: boolean;
  skeletonRows?: number;
  /** Grey rows with a round picture on the left. */
  skeletonAvatar?: boolean;
  empty?: ReactNode;
  className?: string;
  itemClassName?: string;
  label?: string;
}

interface ItemProps<R> {
  item: R;
  render: (item: R) => ReactNode;
  className?: string;
}
const Item = memo(function ItemImpl<R>({ item, render, className }: ItemProps<R>) {
  return <li className={className}>{render(item)}</li>;
}) as <R>(p: ItemProps<R>) => ReactNode;

/**
 * A list of cards or rows (phones, follow-ups, announcements, boards). Same rules as DataTable.
 * Pass a `renderItem` that does not change on every draw (define it outside the screen, or with
 * useCallback), otherwise every row redraws.
 */
export function DataList<R>({
  items,
  renderItem,
  itemKey = defaultKey,
  loading,
  refreshing,
  skeletonRows = 5,
  skeletonAvatar,
  empty,
  className,
  itemClassName,
  label,
}: DataListProps<R>) {
  const first = loading || items === undefined;
  const keys = first ? [] : items.map(itemKey);
  const isFresh = useSeen()(keys);
  if (first) return <SkeletonList rows={skeletonRows} avatar={skeletonAvatar} />;
  if (!items.length)
    return <>{empty ?? <p className="hd-table__empty">{t("core.table.empty")}</p>}</>;
  return (
    <ul
      className={["hd-live-list", "hd-live", className ?? ""].filter(Boolean).join(" ")}
      data-refreshing={refreshing ? "true" : undefined}
      aria-busy={refreshing || undefined}
      aria-label={label}
    >
      {items.map((it, i) => (
        <Item
          key={keys[i]}
          item={it}
          render={renderItem}
          className={
            [itemClassName ?? "", isFresh(keys[i]!) ? "hd-live-row--new" : ""]
              .filter(Boolean)
              .join(" ") || undefined
          }
        />
      ))}
    </ul>
  );
}
