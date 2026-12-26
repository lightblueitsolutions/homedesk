"use client";

import Link from "next/link";
import { useEffect, useState } from "react";
import { useFormats } from "@/core/regional/RegionalProvider";
import { t as plain } from "@/core/i18n";
import type { CustomerHistory } from "../types";
import { useCustomers, useLabelled } from "./CustomersProvider";

/** How many are listed under a number; the customer's page has them all. */
const SHOWN = 5;

/**
 * The open orders of a known mobile, while a new one is written down (Phase 1 section 7.2,
 * DL-5918). Only orders this person may see. It is a help, never a step: when it cannot be read,
 * nothing shows and the entry goes on.
 */
export function OpenOrders({ customerId }: { customerId: string }) {
  const { repo } = useCustomers();
  const t = useLabelled();
  const formats = useFormats();
  const [read, setRead] = useState<{ id: string; data: CustomerHistory | null } | null>(null);
  useEffect(() => {
    let live = true;
    void repo
      .history(customerId, SHOWN)
      .catch(() => null)
      .then((data) => live && setRead({ id: customerId, data }));
    return () => {
      live = false;
    };
  }, [repo, customerId]);
  const orders = read?.id === customerId ? read.data?.orders : null;
  if (!orders?.open) return null;
  const rows = orders.rows.filter((o) => o.is_open);
  const more = orders.open - rows.length;
  return (
    <div className="cust-open-orders" role="status">
      <strong>{t("customers.lookup.openOrders", { count: orders.open })}</strong>
      <ul className="cust-list">
        {rows.map((o) => (
          <li key={o.id} className="cust-list__item">
            <div className="cust-list__main">
              <Link
                className="cust-number"
                href={`/jobs/${o.id}`}
                target="_blank"
                rel="noopener noreferrer"
              >
                {o.job_number}
              </Link>
              <span className="cust-muted">
                {[
                  o.workspace_name,
                  o.is_pending_lead ? plain("jobs.sheet.pendingLead") : o.stage_name,
                  o.requested_on
                    ? t("customers.history.asked", { day: formats.day(o.requested_on) })
                    : null,
                ]
                  .filter(Boolean)
                  .join(" · ")}
              </span>
              {o.needs_text ? <span className="cust-history__need">{o.needs_text}</span> : null}
            </div>
          </li>
        ))}
      </ul>
      {more > 0 ? (
        <p className="cust-muted">{t("customers.lookup.openOrdersMore", { count: more })}</p>
      ) : null}
    </div>
  );
}
