"use client";
import { useEffect } from "react";

/**
 * Labels browser error reports with the company's internal id and the person's role (never a
 * name, email or phone). Renders nothing; loads nothing when Sentry is off.
 */
export function ReportTags({ tenantId, role }: { tenantId: string; role: string }) {
  useEffect(() => {
    if (!process.env.NEXT_PUBLIC_SENTRY_DSN) return;
    void import("./report-tags").then((m) => m.setReportTags({ tenantId, role }));
  }, [tenantId, role]);
  return null;
}
