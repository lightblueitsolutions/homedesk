"use client";

import Link from "next/link";
import { useRouter } from "next/navigation";
import { use, useMemo } from "react";
import { Badge, Button, Card, DataTable, SkeletonList, type Column } from "@/core/ui";
import { useLabelled } from "./CustomersProvider";
import { FlagChips } from "./FlagChips";
import { formatLastOrder, initials } from "./format";
import type { BranchOption, CustomerListExtras, CustomerListRow, DirectoryStart } from "../types";
import { useFormats } from "@/core/regional/RegionalProvider";
import { displayPhone } from "@/core/phone";

export const PAGE = 50;
export const NO_EXTRAS: CustomerListExtras = { points_on: false, members_on: false, rows: [] };

/** What the directory holds now. `rows` is null until its first answer has arrived. */
export interface DirectoryNow {
  rows: CustomerListRow[] | null;
  extras: CustomerListExtras;
  branches: BranchOption[];
}

/** The first page that came with the screen, until the directory holds an answer of its own. */
function useStart(now: DirectoryNow, first: Promise<DirectoryStart | null> | undefined) {
  return now.rows === null && first ? use(first) : null;
}

/** "2,500 customers", in the bar above the list. */
export function DirectoryCount({
  now,
  first,
}: {
  now: DirectoryNow;
  first?: Promise<DirectoryStart | null>;
}) {
  const formats = useFormats();
  const t = useLabelled();
  const start = useStart(now, first);
  const rows = start ? start.rows : now.rows;
  const total = rows?.[0]?.total_count ?? 0;
  if (rows === null) return t("customers.list.loading");
  return total === 1
    ? t("customers.list.countOne")
    : t("customers.list.count", { n: formats.count(total) });
}

/** The way to the points about to end, for a company that gives points. */
export function PointsEndingButton({
  now,
  first,
}: {
  now: DirectoryNow;
  first?: Promise<DirectoryStart | null>;
}) {
  const t = useLabelled();
  const router = useRouter();
  const shown = useStart(now, first) ?? now;
  if (!shown.rows?.length || !shown.extras.points_on) return null;
  return (
    <Button variant="secondary" onClick={() => router.push("/customers/points-ending")}>
      {t("loyalty.ending.open")}
    </Button>
  );
}

/**
 * The people on one page of the directory, with the buttons to the next. It draws the first page
 * the server read with the screen, so the list is there before the page's code is (DL-5744).
 */
export function DirectoryList({
  now,
  first,
  page,
  onPage,
  refreshing,
}: {
  now: DirectoryNow;
  first?: Promise<DirectoryStart | null>;
  page: number;
  onPage: (page: number) => void;
  refreshing: boolean;
}) {
  const formats = useFormats();
  const t = useLabelled();
  const router = useRouter();
  const start = useStart(now, first);
  const rows = start ? start.rows : now.rows;
  const branches = start ? start.branches : now.branches;

  const branchName = useMemo(() => new Map(branches.map((b) => [b.id, b.name])), [branches]);
  const total = rows?.[0]?.total_count ?? 0;

  // Extras belong to the rows they were read for; until the new ones arrive, the old ones stay
  // (same people, same columns), so the table does not flicker while typing.
  const loaded = start ? start.extras : now.extras;
  const extras = rows && rows.length > 0 ? loaded : NO_EXTRAS;
  const extra = useMemo(() => new Map(extras.rows.map((e) => [e.id, e])), [extras]);
  const area = (r: CustomerListRow) =>
    r.default_address ? [r.default_address, r.default_pin_code].filter(Boolean).join(" · ") : "";
  const orders = (r: CustomerListRow) => extra.get(r.id)?.orders;
  const points = (r: CustomerListRow) => {
    const p = extra.get(r.id)?.points;
    return p === null || p === undefined ? "" : formats.points(p);
  };
  const memberChip = (r: CustomerListRow) =>
    extras.members_on && extra.get(r.id)?.is_member ? (
      <Badge tone="brand" dot={false}>
        {t("customers.list.member")}
      </Badge>
    ) : null;

  const columns: Column<CustomerListRow>[] = [
    {
      key: "name",
      header: t("customers.list.colName"),
      width: "30%",
      render: (r) => (
        <span className="cust-dir__who">
          <span className="cust-dir__avatar" aria-hidden="true">
            {initials(r.name)}
          </span>
          <span className="cust-dir__who-text">
            <Link href={`/customers/${r.id}`} className="cust-dir__name">
              {r.name}
            </Link>
            {memberChip(r)}
            <FlagChips flags={r.flags} />
            {r.status === "merged" ? (
              <span className="cust-muted">{t("customers.list.merged")}</span>
            ) : null}
          </span>
        </span>
      ),
    },
    {
      key: "mobile",
      header: t("customers.list.colMobile"),
      width: "128px",
      render: (r) => <span className="cust-dir__mobile">{displayPhone(r.mobile)}</span>,
    },
    {
      key: "area",
      header: t("customers.list.colArea"),
      render: (r) => (
        <>
          <span className="cust-dir__area" title={area(r) || undefined}>
            {area(r)}
          </span>
          {branches.length > 1 ? (
            <span className="cust-dir__area cust-dir__area-branch">
              {branchName.get(r.preferred_branch_id ?? "") ?? ""}
            </span>
          ) : null}
        </>
      ),
    },
    ...(branches.length > 1
      ? [
          {
            key: "branch",
            header: t("customers.list.colBranch"),
            render: (r: CustomerListRow) => (
              <span className="cust-dir__area">
                {branchName.get(r.preferred_branch_id ?? "") ?? ""}
              </span>
            ),
          } satisfies Column<CustomerListRow>,
        ]
      : []),
    {
      key: "orders",
      header: t("customers.list.colOrders"),
      numeric: true,
      width: "72px",
      render: (r) => orders(r) ?? "",
    },
    ...(extras.points_on
      ? [
          {
            key: "points",
            header: t("customers.list.colPoints"),
            numeric: true,
            width: "80px",
            render: (r: CustomerListRow) => points(r),
          } satisfies Column<CustomerListRow>,
        ]
      : []),
    {
      key: "lastJob",
      header: t("customers.list.colLastOrder"),
      align: "right",
      width: "112px",
      render: (r) => (
        <span className="cust-dir__last">{formatLastOrder(r.last_job_at, formats)}</span>
      ),
    },
  ];

  return (
    <>
      <div className="hd-live" data-refreshing={refreshing || undefined} aria-busy={refreshing}>
        <Card flush>
          <div
            className={`cust-table-wide cust-dir__table${branches.length > 1 ? " cust-dir__table--branch" : ""}`}
          >
            <DataTable
              dense
              columns={columns}
              rows={rows ?? undefined}
              skeletonRows={8}
              label={t("customers.list.title")}
              empty={t("customers.list.empty")}
              onRowClick={(r) => router.push(`/customers/${r.id}`)}
            />
          </div>
          {rows === null ? (
            <div className="cust-cards">
              <SkeletonList rows={6} avatar />
            </div>
          ) : null}
          <ul className="cust-cards" aria-label={t("customers.list.title")}>
            {(rows ?? []).map((r) => (
              <li key={r.id} className="cust-card">
                <Link href={`/customers/${r.id}`} className="cust-card__link">
                  <span className="cust-dir__who">
                    <span className="cust-dir__avatar" aria-hidden="true">
                      {initials(r.name)}
                    </span>
                    <span className="cust-card__name">{r.name}</span>
                  </span>
                  <span className="cust-card__mobile">{displayPhone(r.mobile)}</span>
                </Link>
                {area(r) ? <span className="cust-muted">{area(r)}</span> : null}
                <span className="cust-dir__chips">
                  {memberChip(r)}
                  <FlagChips flags={r.flags} />
                </span>
                <span className="cust-dir__meta">
                  {[
                    orders(r) === undefined
                      ? null
                      : orders(r) === 1
                        ? t("customers.list.ordersCountOne")
                        : t("customers.list.ordersCount", { n: orders(r) ?? 0 }),
                    !extras.points_on || !points(r)
                      ? null
                      : Number(extra.get(r.id)?.points) === 1
                        ? t("customers.list.pointsCountOne")
                        : t("customers.list.pointsCount", { n: points(r) }),
                    branches.length > 1 ? branchName.get(r.preferred_branch_id ?? "") : null,
                    t("customers.list.lastOrderOn", {
                      when: formatLastOrder(r.last_job_at, formats),
                    }),
                  ]
                    .filter(Boolean)
                    .join(" · ")}
                </span>
              </li>
            ))}
            {rows !== null && rows.length === 0 ? (
              <li className="app-empty">{t("customers.list.empty")}</li>
            ) : null}
          </ul>
        </Card>
      </div>

      {total > PAGE ? (
        <div className="cust-pager">
          <Button variant="secondary" disabled={page === 0} onClick={() => onPage(page - 1)}>
            {t("customers.list.previous")}
          </Button>
          <span className="cust-muted">
            {t("customers.list.pageOf", {
              from: page * PAGE + 1,
              to: Math.min(total, (page + 1) * PAGE),
              total,
            })}
          </span>
          <Button
            variant="secondary"
            disabled={(page + 1) * PAGE >= total}
            onClick={() => onPage(page + 1)}
          >
            {t("customers.list.next")}
          </Button>
        </div>
      ) : null}
    </>
  );
}
