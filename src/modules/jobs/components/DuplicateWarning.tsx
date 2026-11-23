"use client";

import Link from "next/link";
import { useState } from "react";
import { Button, Input } from "@/core/ui";
import { t } from "@/core/i18n";
import { Field } from "@/modules/customers/components/Field";
import type { DuplicateJob } from "../model";

/**
 * Duplicate guard (Phase 1 sections 6.4 and 7.3): this mobile already has an open job in the same
 * workspace from the last 24 hours. Shows a link to each one; staff may still continue, with a
 * reason that is kept in the new job's history.
 */
export function DuplicateWarning({
  duplicates,
  busy,
  onBack,
  onContinue,
}: {
  duplicates: DuplicateJob[];
  busy: boolean;
  onBack: () => void;
  onContinue: (reason: string) => void;
}) {
  const [reason, setReason] = useState("");
  return (
    <section className="jobs-duplicate" role="alert" aria-labelledby="jobs-duplicate-title">
      <h2 id="jobs-duplicate-title" className="jobs-duplicate__title">
        {t("jobs.duplicate.title")}
      </h2>
      <p>{t("jobs.duplicate.body")}</p>
      {duplicates.length ? null : <p>{t("jobs.duplicate.hidden")}</p>}
      <ul className="jobs-duplicate__list" hidden={!duplicates.length}>
        {duplicates.map((d) => (
          <li key={d.id}>
            <Link href={`/jobs/${d.id}`} target="_blank" rel="noopener">
              {t("jobs.duplicate.open", { number: d.job_number })}
            </Link>
          </li>
        ))}
      </ul>
      <Field label={t("jobs.duplicate.reason")} hint={t("jobs.duplicate.reasonHint")} required>
        <Input value={reason} maxLength={300} onChange={(e) => setReason(e.target.value)} />
      </Field>
      <div className="jobs-actions">
        <Button variant="ghost" onClick={onBack}>
          {t("jobs.duplicate.back")}
        </Button>
        <Button
          variant="primary"
          disabled={busy || !reason.trim()}
          onClick={() => onContinue(reason.trim())}
        >
          {t("jobs.duplicate.continue")}
        </Button>
      </div>
    </section>
  );
}
