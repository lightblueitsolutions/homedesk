"use client";

import Link from "next/link";
import { t } from "@/core/i18n";
import { useFormats } from "@/core/regional/RegionalProvider";
import { Badge, Card } from "@/core/ui";
import type { FoundOrders } from "../model";

/**
 * The orders part of the search at the top (Phase 1 sections 6.1 and 6.5, DL-5916): found by order
 * number or by bill number. The database sends only orders this person may open.
 */
export function OrdersFound({ query, found }: { query: string; found: FoundOrders | null }) {
  const formats = useFormats();
  const rows = found?.rows ?? [];
  return (
    <Card title={t("jobs.search.title")}>
      {rows.length === 0 ? (
        <p className="cust-muted">
          {t(
            !found
              ? "jobs.search.failed"
              : query.trim()
                ? "jobs.search.none"
                : "customers.search.tooShort",
          )}
        </p>
      ) : null}
      <ul className="cust-list" data-testid="orders-found">
        {rows.map((o) => (
          <li key={o.id} className="cust-list__item">
            <div className="cust-list__main">
              <span className="cust-list__title">
                <Link className="cust-number" href={`/jobs/${o.id}`}>
                  {o.job_number}
                </Link>
                {o.customer_name ? <strong>{o.customer_name}</strong> : null}
                <Badge
                  dot={false}
                  tone={
                    o.is_cancelled
                      ? "danger"
                      : o.is_completed
                        ? "brand"
                        : o.is_pending_lead
                          ? "warn"
                          : "info"
                  }
                >
                  {o.is_cancelled
                    ? t("jobs.sheet.cancelled")
                    : o.is_completed
                      ? t("jobs.sheet.completed")
                      : o.is_pending_lead
                        ? t("jobs.sheet.pendingLead")
                        : (o.stage_name ?? "")}
                </Badge>
              </span>
              {o.bill_numbers ? (
                <span>{t("jobs.search.bill", { number: o.bill_numbers })}</span>
              ) : null}
              <span className="cust-muted">
                {[
                  o.requested_on ? formats.day(o.requested_on) : null,
                  o.workspace_name,
                  o.branch_name,
                  o.needs_text,
                ]
                  .filter(Boolean)
                  .join(" · ")}
              </span>
            </div>
          </li>
        ))}
      </ul>
      {found?.has_more ? <p className="cust-muted">{t("jobs.search.more")}</p> : null}
    </Card>
  );
}
