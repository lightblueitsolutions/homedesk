"use client";

import Link from "next/link";
import { Card } from "@/core/ui";
import { t } from "@/core/i18n";
import { useFormats } from "@/core/regional/RegionalProvider";
import "@/modules/complaints/ui/complaints.css";

/**
 * On an order: which recurring order made it and for which planned date (the order may have moved),
 * or "Make this repeat" once it is finished, for whoever manages recurring orders there.
 */
export function JobRecurringPanel({
  jobId,
  planId,
  plannedOn,
  canRepeat,
}: {
  jobId: string;
  planId: string | null;
  plannedOn: string | null;
  canRepeat: boolean;
}) {
  const formats = useFormats();
  if (!planId && !canRepeat) return null;
  return (
    <Card title={t("recurring.panel.title")}>
      {planId ? (
        <p className="cmp-text">
          {plannedOn ? t("recurring.panel.fromPlan", { date: formats.weekday(plannedOn) }) : null}
        </p>
      ) : null}
      <div className="cmp-actions cmp-actions--start">
        {planId ? (
          <Link className="cmp-button-link" href={`/recurring/${planId}`}>
            {t("recurring.panel.openPlan")}
          </Link>
        ) : (
          <Link className="cmp-button-link" href={`/recurring/new?job=${jobId}`}>
            {t("recurring.panel.makeRepeat")}
          </Link>
        )}
      </div>
    </Card>
  );
}
