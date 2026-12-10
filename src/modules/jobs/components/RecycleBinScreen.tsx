"use client";
import { keyed } from "@/core/idempotency/keyed";
import type { WithKey } from "@/core/idempotency/keyed";

import Link from "next/link";
import { useRouter } from "next/navigation";
import { useState } from "react";
import { Button, PageHeader } from "@/core/ui";
import { t } from "@/core/i18n";
import { formatShortDate } from "@/core/dates";
import type { JobsErrorKey, JobsResult } from "../model";
import { ErrorList } from "./ErrorList";

export interface BinRow {
  id: string;
  recordTable: string;
  customerId: string | null;
  jobId: string | null;
  deletedAt: string;
  reason: string | null;
}

/** Deleted addresses, notes, photos and job field values, restorable for 90 days (7.9). */
export function RecycleBinScreen({
  items,
  timeZone,
  restore,
}: {
  items: BinRow[];
  timeZone: string;
  restore: WithKey<(id: string) => Promise<JobsResult>>;
}) {
  const router = useRouter();
  const [busy, setBusy] = useState<string | null>(null);
  const [errors, setErrors] = useState<JobsErrorKey[]>([]);
  const run = async (id: string) => {
    setBusy(id);
    setErrors([]);
    const r = await keyed(restore)(id);
    setBusy(null);
    if (!r.ok) setErrors(r.errors);
    else router.refresh();
  };
  return (
    <div className="app-stack">
      <PageHeader title={t("jobs.bin.title")} breadcrumbs={[t("jobs.nav.group")]} />
      <p className="jobs-muted">{t("jobs.bin.intro")}</p>
      <ErrorList errors={errors} />
      {items.length === 0 ? (
        <p className="app-empty">{t("jobs.bin.empty")}</p>
      ) : (
        <ul className="jobs-bin">
          {items.map((i) => (
            <li key={i.id} className="jobs-bin__row">
              <div className="jobs-bin__text">
                <strong>{t(`jobs.bin.kind.${i.recordTable}`)}</strong>
                <span className="jobs-muted" suppressHydrationWarning>
                  {t("jobs.bin.deletedOn", {
                    date: formatShortDate(new Date(i.deletedAt), timeZone),
                  })}
                </span>
                {i.reason ? <span>{i.reason}</span> : null}
                {i.jobId ? (
                  <Link href={`/jobs/${i.jobId}`}>{t("jobs.bin.openJob")}</Link>
                ) : i.customerId ? (
                  <Link href={`/customers/${i.customerId}`}>{t("jobs.bin.openCustomer")}</Link>
                ) : null}
              </div>
              <Button
                variant="secondary"
                size="sm"
                disabled={busy !== null}
                onClick={() => void run(i.id)}
              >
                {t("jobs.bin.restore")}
              </Button>
            </li>
          ))}
        </ul>
      )}
    </div>
  );
}
