"use client";
import { useEffect } from "react";
import { reportTags } from "./sentry-options";

/**
 * Labels browser error reports with the company's internal id and the person's role (never a
 * name, email or phone). Renders nothing; loads nothing when Sentry is off.
 */
export function ReportTags({ tenantId, role }: { tenantId: string; role: string }) {
  useEffect(() => {
    if (!process.env.NEXT_PUBLIC_SENTRY_DSN) return;
    void import("@sentry/nextjs").then((Sentry) => Sentry.setTags(reportTags({ tenantId, role })));
  }, [tenantId, role]);
  return null;
}
