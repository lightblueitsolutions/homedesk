"use client";

import { useRouter } from "next/navigation";
import { Suspense, useEffect, useRef, useState } from "react";
import { Button, Icon, Input, PageHeader, Select, Toggle } from "@/core/ui";
import { Field } from "./Field";
import { useCustomers, useLabelled } from "./CustomersProvider";
import {
  DirectoryCount,
  DirectoryList,
  NO_EXTRAS,
  PAGE,
  PointsEndingButton,
} from "./DirectoryList";
import { QuickCreate } from "./QuickCreate";
import { errorText } from "./format";
import {
  LAST_JOB_FILTERS,
  SORTS,
  type BranchOption,
  type CustomerListExtras,
  type CustomerListRow,
  type DirectoryStart,
  type FlagType,
  type LastJobFilter,
  type Sort,
} from "../types";

/** The search a freshly opened directory shows: everybody, the latest order first. */
const START_KEY = JSON.stringify(["", "", "", "any", "recent", 0]);

/** First pages already shown once. A screen that comes back from the browser's memory asks again. */
const shown = new WeakSet<Promise<DirectoryStart | null>>();

/**
 * Customer directory (Phase 1 section 6.1), laid out as the approved prototype (DL-2200): one
 * search box up front, the other filters behind one "More filters" switch, and the prototype's
 * columns (name with initials and chips, mobile, area, orders, points, last order).
 *
 * `first` is the first page, read by the server while it draws the screen (DL-5744). Without it,
 * or when it could not be read (null), the browser asks for the page itself.
 */
export function CustomerDirectory({ first }: { first?: Promise<DirectoryStart | null> }) {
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

  // The rows whose orders and points came with them, so they are not read a second time.
  const complete = useRef<CustomerListRow[] | null>(null);
  const now = { rows, extras: loaded, branches };

  useEffect(() => {
    let live = true;
    const given = first && !shown.has(first) ? first : Promise.resolve(null);
    void given.then((start) => {
      if (!live) return;
      if (start) {
        setBranches(start.branches);
        setFlagTypes(start.flagTypes);
        return;
      }
      repo
        .branches()
        .then(setBranches)
        .catch(() => setBranches([]));
      repo
        .flagTypes()
        .then(setFlagTypes)
        .catch(() => setFlagTypes([]));
    });
    return () => {
      live = false;
    };
  }, [repo, first]);

  const searchKey = JSON.stringify([query, branchId, flagTypeId, lastJob, sort, page]);
  const refreshing = rows !== null && shownFor !== searchKey;

  useEffect(() => {
    let live = true;
    const key = JSON.stringify([query, branchId, flagTypeId, lastJob, sort, page]);
    const ask = () =>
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
    let timer: ReturnType<typeof setTimeout> | undefined;
    if (first && key === START_KEY && !shown.has(first)) {
      shown.add(first);
      void first.then((start) => {
        if (!live) return;
        if (!start) return void ask();
        complete.current = start.rows;
        setRows(start.rows);
        setLoaded(start.extras);
        setShownFor(key);
        setError(null);
      });
    } else timer = setTimeout(ask, 200);
    return () => {
      live = false;
      clearTimeout(timer);
    };
  }, [repo, first, query, branchId, flagTypeId, lastJob, sort, page]);

  // Orders, points and the Member chip for the rows on screen (one small read per page, DL-2201).
  // A failure leaves the columns empty; the list itself still works.
  useEffect(() => {
    if (!rows || rows.length === 0 || rows === complete.current) return;
    let live = true;
    repo
      .listExtras(rows.map((r) => r.id))
      .then((e) => live && setLoaded(e ?? NO_EXTRAS))
      .catch(() => live && setLoaded(NO_EXTRAS));
    return () => {
      live = false;
    };
  }, [repo, rows]);

  const inUse = [branchId !== "", flagTypeId !== "", lastJob !== "any", sort !== "recent"].filter(
    Boolean,
  ).length;

  const reset = (fn: () => void) => {
    fn();
    setPage(0);
  };

  return (
    <div className="cust-page">
      <PageHeader title={t("customers.list.title")} breadcrumbs={[t("customers.nav.group")]} />

      <div className="cust-dir__bar">
        <p className="cust-dir__count" aria-live="polite">
          <Suspense fallback={t("customers.list.loading")}>
            <DirectoryCount now={now} first={first} />
          </Suspense>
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
          <Suspense>
            <PointsEndingButton now={now} first={first} />
          </Suspense>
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

      <Suspense
        fallback={<DirectoryList now={now} page={page} onPage={setPage} refreshing={false} />}
      >
        <DirectoryList
          now={now}
          first={first}
          page={page}
          onPage={setPage}
          refreshing={refreshing}
        />
      </Suspense>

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
