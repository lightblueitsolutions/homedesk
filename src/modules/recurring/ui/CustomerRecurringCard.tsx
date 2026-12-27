"use client";

import Link from "next/link";
import { Card } from "@/core/ui";
import { t } from "@/core/i18n";
import { useFormats } from "@/core/regional/RegionalProvider";
import { repeatText, type PlanList } from "../model";
import { StatusBadge } from "./parts";

/** On the customer page: their recurring orders, running ones first, and a new one. */
export function CustomerRecurringCard({
  customerId,
  plans,
  canManage,
}: {
  customerId: string;
  plans: PlanList;
  canManage: boolean;
}) {
  const formats = useFormats();
  return (
    <Card title={t("recurring.panel.title")}>
      {plans.rows.length ? (
        plans.rows.map((r) => (
          <div key={r.id} className="rec-line">
            <span className="rec-line__main">
              <Link className="cmp-link" href={`/recurring/${r.id}`}>
                {r.needs_text}
              </Link>
              <span className="cmp-muted">
                {[
                  repeatText(r),
                  r.next_on ? t("recurring.list.next", { date: formats.weekday(r.next_on) }) : null,
                  r.workspace_name,
                ]
                  .filter(Boolean)
                  .join(" · ")}
              </span>
            </span>
            <StatusBadge status={r.status} />
          </div>
        ))
      ) : (
        <p className="cmp-muted">{t("recurring.panel.empty")}</p>
      )}
      {canManage ? (
        <div className="cmp-actions cmp-actions--start">
          <Link className="cmp-button-link" href={`/recurring/new?customer=${customerId}`}>
            {t("recurring.panel.new")}
          </Link>
        </div>
      ) : null}
    </Card>
  );
}
