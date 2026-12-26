"use client";

import Link from "next/link";
import { useEffect, useState } from "react";
import { Card, PageHeader, SkeletonList } from "@/core/ui";
import { useCustomers, useLabelled } from "./CustomersProvider";
import { FlagChips } from "./FlagChips";
import { errorText } from "./format";
import type { CustomerListRow } from "../types";
import { displayPhone } from "@/core/phone";

/**
 * Global search results (Phase 1 section 6.1): the customers part. Results are limited by the
 * viewer's permissions in the database. The jobs and money modules add job and invoice number
 * results through their own search providers.
 */
export function SearchResults({ query }: { query: string }) {
  const { repo, viewer } = useCustomers();
  const t = useLabelled();
  // The rows and the words they were found for: a new search keeps the old rows, dimmed, until
  // the new ones arrive (standard 8.1 section 25.6).
  const [found, setFound] = useState<{ query: string; rows: CustomerListRow[] } | null>(null);
  const [error, setError] = useState<string | null>(null);
  const searchable = viewer.permissions.view && query.trim().length >= 2;
  useEffect(() => {
    if (!searchable) return;
    let live = true;
    repo
      .find({ query, limit: 20 })
      .then((r) => live && setFound({ query, rows: r }))
      .catch((e) => live && setError(errorText(e)));
    return () => {
      live = false;
    };
  }, [repo, query, searchable]);
  const shown = searchable ? (found?.rows ?? null) : [];
  const refreshing = searchable && found !== null && found.query !== query;
  return (
    <div className="cust-page">
      <PageHeader
        title={
          query.trim() ? t("customers.search.title", { query }) : t("customers.search.titleEmpty")
        }
      />
      {error ? (
        <p className="cust-error" role="alert">
          {error}
        </p>
      ) : null}
      <Card title={t("customers.search.customers")}>
        {shown === null ? <SkeletonList rows={4} /> : null}
        {shown?.length === 0 ? (
          <p className="cust-muted">
            {t(query.trim().length < 2 ? "customers.search.tooShort" : "customers.search.none")}
          </p>
        ) : null}
        <ul
          className="cust-list hd-live"
          data-refreshing={refreshing ? "true" : undefined}
          aria-busy={refreshing || undefined}
        >
          {(shown ?? []).map((r) => (
            <li key={r.id} className="cust-list__item">
              <div className="cust-list__main">
                <Link href={`/customers/${r.id}`}>{r.name}</Link>
                <span className="cust-muted">{displayPhone(r.mobile)}</span>
              </div>
              <FlagChips flags={r.flags} />
            </li>
          ))}
        </ul>
      </Card>
    </div>
  );
}
