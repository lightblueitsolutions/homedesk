"use client";
import { keyedAnswer } from "@/core/idempotency/keyed";
import type { WithKey } from "@/core/idempotency/keyed";

import Link from "next/link";
import { useState } from "react";
import { ActionButton, PageHeader, toast, useRefreshAndWait } from "@/core/ui";
import { t } from "@/core/i18n";
import { useFormats } from "@/core/regional/RegionalProvider";
import type { JobsResult } from "../model";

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
  restore,
}: {
  items: BinRow[];
  restore: WithKey<(id: string) => Promise<JobsResult>>;
}) {
  const formats = useFormats();
  const [, refreshAndWait] = useRefreshAndWait();
  const [busy, setBusy] = useState<string | null>(null);
  const run = async (id: string) => {
    setBusy(id);
    const r = await keyedAnswer(restore, "RecycleBinScreen.restore")(id);
    // The button keeps turning until the list has re-read, so the row never flickers back.
    if (r.ok) await refreshAndWait();
    else toast.error(r.errors.map((e) => t(`jobs.errors.${e}`)).join(" "));
    setBusy(null);
  };
  return (
    <div className="app-stack">
      <PageHeader title={t("jobs.bin.title")} breadcrumbs={[t("jobs.nav.group")]} />
      <p className="jobs-muted">{t("jobs.bin.intro")}</p>
      {items.length === 0 ? (
        <p className="app-empty">{t("jobs.bin.empty")}</p>
      ) : (
        <ul className="jobs-bin">
          {items.map((i) => (
            <li key={i.id} className="jobs-bin__row">
              <div className="jobs-bin__text">
                <strong>{t(`jobs.bin.kind.${i.recordTable}`)}</strong>
                <span className="jobs-muted">
                  {t("jobs.bin.deletedOn", {
                    date: formats.date(i.deletedAt),
                  })}
                </span>
                {i.reason ? <span>{i.reason}</span> : null}
                {i.jobId ? (
                  <Link href={`/jobs/${i.jobId}`}>{t("jobs.bin.openJob")}</Link>
                ) : i.customerId ? (
                  <Link href={`/customers/${i.customerId}`}>{t("jobs.bin.openCustomer")}</Link>
                ) : null}
              </div>
              <ActionButton
                variant="secondary"
                size="sm"
                disabled={busy !== null && busy !== i.id}
                busy={busy === i.id}
                busyLabel={t("core.feel.working")}
                doneLabel={false}
                onAction={() => run(i.id)}
              >
                {t("jobs.bin.restore")}
              </ActionButton>
            </li>
          ))}
        </ul>
      )}
    </div>
  );
}
