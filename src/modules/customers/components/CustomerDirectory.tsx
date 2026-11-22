"use client";

import Link from "next/link";
import { useRouter } from "next/navigation";
import { useEffect, useMemo, useState } from "react";
import { Button, Card, DataTable, Icon, Input, PageHeader, Select, type Column } from "@/core/ui";
import { Field } from "./Field";
import { useCustomers, useLabelled } from "./CustomersProvider";
import { FlagChips } from "./FlagChips";
import { QuickCreate } from "./QuickCreate";
import { errorText, formatDate } from "./format";
import { formatPhone } from "../lib/phone";
import {
  LAST_JOB_FILTERS,
  SORTS,
  type BranchOption,
  type CustomerListRow,
  type FlagType,
  type LastJobFilter,
  type Sort,
} from "../types";

const PAGE = 50;

/** Customer directory (Phase 1 section 6.1): search by mobile, name or pin code; filters; sort. */
export function CustomerDirectory() {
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
  const [error, setError] = useState<string | null>(null);
  const [branches, setBranches] = useState<BranchOption[]>([]);
  const [flagTypes, setFlagTypes] = useState<FlagType[]>([]);
  const [creating, setCreating] = useState(false);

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

  useEffect(() => {
    let live = true;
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
        .then((r) => live && (setRows(r), setError(null)))
        .catch((e) => live && setError(errorText(e)));
    }, 200);
    return () => {
      live = false;
      clearTimeout(timer);
    };
  }, [repo, query, branchId, flagTypeId, lastJob, sort, page]);

  const branchName = useMemo(() => new Map(branches.map((b) => [b.id, b.name])), [branches]);
  const total = rows?.[0]?.total_count ?? 0;

  const columns: Column<CustomerListRow>[] = [
    {
      key: "name",
      header: t("customers.list.colName"),
      render: (r) => (
        <span className="cust-cell-name">
          <Link href={`/customers/${r.id}`}>{r.name}</Link>
          {r.status === "merged" ? (
            <span className="cust-muted">{t("customers.list.merged")}</span>
          ) : null}
        </span>
      ),
    },
    {
      key: "mobile",
      header: t("customers.list.colMobile"),
      code: true,
      render: (r) => formatPhone(r.mobile),
    },
    {
      key: "address",
      header: t("customers.list.colAddress"),
      render: (r) =>
        r.default_address ? `${r.default_address} · ${r.default_pin_code ?? ""}` : "",
    },
    {
      key: "flags",
      header: t("customers.list.colFlags"),
      render: (r) => <FlagChips flags={r.flags} />,
    },
    {
      key: "branch",
      header: t("customers.list.colBranch"),
      render: (r) => branchName.get(r.preferred_branch_id ?? "") ?? "",
    },
    {
      key: "lastJob",
      header: t("customers.list.colLastJob"),
      render: (r) => formatDate(r.last_job_at) || t("customers.list.never"),
    },
  ];

  const reset = (fn: () => void) => {
    fn();
    setPage(0);
  };

  return (
    <div className="cust-page">
      <PageHeader
        title={t("customers.list.title")}
        breadcrumbs={[t("customers.nav.group")]}
        actions={
          <div className="cust-actions">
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
        }
      />

      <Card>
        <div className="cust-filters">
          <div className="cust-filters__search">
            <Field label={t("customers.list.search")} hint={t("customers.list.searchHint")}>
              <Input
                type="search"
                value={query}
                autoComplete="off"
                onChange={(e) => reset(() => setQuery(e.target.value))}
                aria-label={t("customers.list.search")}
              />
            </Field>
          </div>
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
      </Card>

      {error ? (
        <p className="cust-error" role="alert">
          {error}
        </p>
      ) : null}

      <Card flush>
        <div className="cust-table-wide">
          <DataTable
            columns={columns}
            rows={rows ?? []}
            empty={rows === null ? t("customers.list.loading") : t("customers.list.empty")}
            onRowClick={(r) => router.push(`/customers/${r.id}`)}
          />
        </div>
        <ul className="cust-cards" aria-label={t("customers.list.title")}>
          {(rows ?? []).map((r) => (
            <li key={r.id} className="cust-card">
              <Link href={`/customers/${r.id}`} className="cust-card__link">
                <span className="cust-card__name">{r.name}</span>
                <span className="cust-card__mobile">{formatPhone(r.mobile)}</span>
              </Link>
              {r.default_address ? (
                <span className="cust-muted">{`${r.default_address} · ${r.default_pin_code ?? ""}`}</span>
              ) : null}
              <FlagChips flags={r.flags} />
            </li>
          ))}
          {rows !== null && rows.length === 0 ? (
            <li className="app-empty">{t("customers.list.empty")}</li>
          ) : null}
        </ul>
      </Card>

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
