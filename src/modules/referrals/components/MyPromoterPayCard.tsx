"use client";

import { Card } from "@/core/ui";
import { t } from "@/core/i18n";
import { formatMoney } from "@/modules/money/model";
import type { PromoterPayPage } from "../model";
import { LineStatusBadge } from "./shared";
import "./referrals.css";

/** A staff promoter's own promoter pay this month, under My earnings. Shown only when they have some. */
export function MyPromoterPayCard({ page, currency }: { page: PromoterPayPage; currency: string }) {
  if (!page.lines.length) return null;
  return (
    <Card title={t("referrals.mine.title")} subtitle={t("referrals.mine.subtitle")}>
      <ul className="ref-list">
        {page.lines.map((l) => (
          <li key={l.id} className="ref-row">
            <div className="ref-row__main">
              <span className="ref-row__name">{l.job_number}</span>
              <span className="ref-muted ref-small">
                {" · "}
                {l.earned_on}
              </span>
            </div>
            <LineStatusBadge status={l.status} />
            <span className="ref-row__amount ref-figure">{formatMoney(l.amount, currency)}</span>
          </li>
        ))}
      </ul>
    </Card>
  );
}
