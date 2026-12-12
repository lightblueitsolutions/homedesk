"use client";

import Link from "next/link";
import { useEffect, useState } from "react";
import { Card, PageHeader } from "@/core/ui";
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
  const [rows, setRows] = useState<CustomerListRow[] | null>(null);
  const [error, setError] = useState<string | null>(null);
  const searchable = viewer.permissions.view && query.trim().length >= 2;
  useEffect(() => {
    if (!searchable) return;
    let live = true;
    repo
      .find({ query, limit: 20 })
      .then((r) => live && setRows(r))
      .catch((e) => live && setError(errorText(e)));
    return () => {
      live = false;
    };
  }, [repo, query, searchable]);
  const shown = searchable ? rows : [];
  return (
    <div className="cust-page">
      <PageHeader title={t("customers.search.title", { query })} />
      {error ? (
        <p className="cust-error" role="alert">
          {error}
        </p>
      ) : null}
      <Card title={t("customers.search.customers")}>
        {shown === null ? <p className="cust-muted">{t("customers.common.loading")}</p> : null}
        {shown?.length === 0 ? <p className="cust-muted">{t("customers.search.none")}</p> : null}
        <ul className="cust-list">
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
