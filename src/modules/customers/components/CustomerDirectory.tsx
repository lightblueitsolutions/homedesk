"use client";

import Link from "next/link";
import { useRouter } from "next/navigation";
import { useEffect, useMemo, useState } from "react";
import {
  Badge,
  Button,
  Card,
  DataTable,
  SkeletonList,
  Icon,
  Input,
  PageHeader,
  Select,
  Toggle,
  type Column,
} from "@/core/ui";
import { Field } from "./Field";
import { useCustomers, useLabelled } from "./CustomersProvider";
import { FlagChips } from "./FlagChips";
import { QuickCreate } from "./QuickCreate";
import { errorText, formatLastOrder, initials } from "./format";
import {
  LAST_JOB_FILTERS,
  SORTS,
  type BranchOption,
  type CustomerListExtras,
  type CustomerListRow,
  type FlagType,
  type LastJobFilter,
  type Sort,
} from "../types";
import { useFormats } from "@/core/regional/RegionalProvider";
import { displayPhone } from "@/core/phone";

const PAGE = 50;
const NO_EXTRAS: CustomerListExtras = { points_on: false, members_on: false, rows: [] };

/**
 * Customer directory (Phase 1 section 6.1), laid out as the approved prototype (DL-2200): one
 * search box up front, the other filters behind one "More filters" switch, and the prototype's
 * columns (name with initials and chips, mobile, area, orders, points, last order).
 */
export function CustomerDirectory() {
  const formats = useFormats();
  const { repo, viewer } = useCustomers();
  const t = useLabelled();
  const router = useRouter();
  const [query, setQuery] = useState("");
  const [branchId, setBranchId] = useState("");
  const [flagTypeId, setFlagTypeId] = useState("");
  const [lastJob, setLastJob] = useState<LastJobFilter>("any");
  const [sort, setSort] = useState<Sort>("recent");
  const [page, setPage] = useState(0);
  const [rows, setRows] = useState<CustomerListRow[] | null>(null);
  // Which search the rows on screen answer; while a newer one loads they stay, dimmed (25.6).
  const [shownFor, setShownFor] = useState("");
  const [error, setError] = useState<string | null>(null);
  const [branches, setBranches] = useState<BranchOption[]>([]);
  const [flagTypes, setFlagTypes] = useState<FlagType[]>([]);
  const [creating, setCreating] = useState(false);
  const [moreFilters, setMoreFilters] = useState(false);
  const [loaded, setLoaded] = useState<CustomerListExtras>(NO_EXTRAS);

  useEffect(() => {
    repo
      .branches()
      .then(setBranches)
      .catch(() => setBranches([]));
    repo
      .flagTypes()
      .then(setFlagTypes)
      .catch(() => setFlagTypes([]));
  }, [repo]);

  const searchKey = JSON.stringify([query, branchId, flagTypeId, lastJob, sort, page]);
  const refreshing = rows !== null && shownFor !== searchKey;

  useEffect(() => {
    let live = true;
    const key = JSON.stringify([query, branchId, flagTypeId, lastJob, sort, page]);
    const timer = setTimeout(() => {
      repo
        .find({
          query,
          branchId: branchId || undefined,
          flagTypeId: flagTypeId || undefined,
          lastJob,
          sort,
          limit: PAGE,
          offset: page * PAGE,
        })
        .then((r) => live && (setRows(r), setShownFor(key), setError(null)))
        .catch((e) => live && (setShownFor(key), setError(errorText(e))));
    }, 200);
    return () => {
      live = false;
      clearTimeout(timer);
    };
  }, [repo, query, branchId, flagTypeId, lastJob, sort, page]);

  // Orders, points and the Member chip for the rows on screen (one small read per page, DL-2201).
  // A failure leaves the columns empty; the list itself still works.
  useEffect(() => {
    if (!rows || rows.length === 0) return;
    let live = true;
    repo
      .listExtras(rows.map((r) => r.id))
      .then((e) => live && setLoaded(e ?? NO_EXTRAS))
      .catch(() => live && setLoaded(NO_EXTRAS));
    return () => {
      live = false;
    };
  }, [repo, rows]);

  const branchName = useMemo(() => new Map(branches.map((b) => [b.id, b.name])), [branches]);
  const total = rows?.[0]?.total_count ?? 0;

  // Extras belong to the rows they were read for; until the new ones arrive, the old ones stay
  // (same people, same columns), so the table does not flicker while typing.
  const extras = rows && rows.length > 0 ? loaded : NO_EXTRAS;
  const extra = useMemo(() => new Map(extras.rows.map((e) => [e.id, e])), [extras]);
  const inUse = [branchId !== "", flagTypeId !== "", lastJob !== "any", sort !== "recent"].filter(
    Boolean,
  ).length;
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
      code: true,
      width: "128px",
      render: (r) => displayPhone(r.mobile),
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

  const reset = (fn: () => void) => {
    fn();
    setPage(0);
  };

  return (
    <div className="cust-page">
      <PageHeader title={t("customers.list.title")} breadcrumbs={[t("customers.nav.group")]} />

      <div className="cust-dir__bar">
        <p className="cust-dir__count" aria-live="polite">
          {rows === null
            ? t("customers.list.loading")
            : total === 1
              ? t("customers.list.countOne")
              : t("customers.list.count", { n: formats.count(total) })}
        </p>
        <div className="cust-dir__search">
          <span className="cust-dir__search-icon" aria-hidden="true">
            <Icon name="search" size={16} />
          </span>
          <Input
            type="search"
            value={query}
            autoComplete="off"
            placeholder={t("customers.list.searchPlaceholder")}
            onChange={(e) => reset(() => setQuery(e.target.value))}
            aria-label={t("customers.list.search")}
          />
        </div>
        <div className="cust-dir__more">
          <Toggle
            checked={moreFilters}
            onChange={setMoreFilters}
            label={t("customers.list.moreFilters")}
            hint={
              !moreFilters && inUse > 0 ? t("customers.list.filtersInUse", { n: inUse }) : undefined
            }
          />
        </div>
        <div className="cust-actions">
          {extras.points_on ? (
            <Button variant="secondary" onClick={() => router.push("/customers/points-ending")}>
              {t("loyalty.ending.open")}
            </Button>
          ) : null}
          {viewer.permissions.import ? (
            <Button variant="secondary" onClick={() => router.push("/customers/import")}>
              {t("customers.list.import")}
            </Button>
          ) : null}
          {viewer.permissions.edit ? (
            <Button
              variant="primary"
              icon={<Icon name="plus" size={16} />}
              onClick={() => setCreating(true)}
            >
              {t("customers.list.add")}
            </Button>
          ) : null}
        </div>
      </div>

      {moreFilters ? (
        <div className="cust-filters cust-dir__filters">
          <Field label={t("customers.list.branch")}>
            <Select
              value={branchId}
              onChange={(e) => reset(() => setBranchId(e.target.value))}
              options={[
                { value: "", label: t("customers.list.allBranches") },
                ...branches.map((b) => ({ value: b.id, label: b.name })),
              ]}
            />
          </Field>
          <Field label={t("customers.list.flag")}>
            <Select
              value={flagTypeId}
              onChange={(e) => reset(() => setFlagTypeId(e.target.value))}
              options={[
                { value: "", label: t("customers.list.anyFlag") },
                ...flagTypes
                  .filter((f) => f.is_active)
                  .map((f) => ({ value: f.id, label: f.name })),
              ]}
            />
          </Field>
          <Field label={t("customers.list.lastJob")}>
            <Select
              value={lastJob}
              onChange={(e) => reset(() => setLastJob(e.target.value as LastJobFilter))}
              options={LAST_JOB_FILTERS.map((v) => ({
                value: v,
                label: t(`customers.list.lastJobOptions.${v}`),
              }))}
            />
          </Field>
          <Field label={t("customers.list.sort")}>
            <Select
              value={sort}
              onChange={(e) => setSort(e.target.value as Sort)}
              options={SORTS.map((v) => ({
                value: v,
                label: t(`customers.list.sortOptions.${v}`),
              }))}
            />
          </Field>
        </div>
      ) : null}

      {error ? (
        <p className="cust-error" role="alert">
          {error}
        </p>
      ) : null}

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
          <Button variant="secondary" disabled={page === 0} onClick={() => setPage((p) => p - 1)}>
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
            onClick={() => setPage((p) => p + 1)}
          >
            {t("customers.list.next")}
          </Button>
        </div>
      ) : null}

      <QuickCreate
        open={creating}
        onClose={() => setCreating(false)}
        onDone={(id) => {
          setCreating(false);
          router.push(`/customers/${id}`);
        }}
      />
    </div>
  );
}
