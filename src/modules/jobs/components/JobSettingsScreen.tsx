"use client";
import { keyed } from "@/core/idempotency/keyed";
import type { WithKey } from "@/core/idempotency/keyed";

import { useState } from "react";
import { Button, Input, PageHeader, Toggle } from "@/core/ui";
import { t } from "@/core/i18n";
import { Field } from "@/modules/customers/components/Field";
import { formatTimeOfDay, parseTimeOfDay, type JobsErrorKey, type JobsResult } from "../model";
import { ErrorList } from "./ErrorList";

/**
 * Company-wide job rules (Ibrahim, DL-011 and DL-012): when unconfirmed pending leads are
 * cancelled each day, and whether only the assigned field person may complete a job.
 */
export function JobSettingsScreen({
  autoCancelAt,
  isCompletionAssignedOnly,
  canEdit,
  save,
}: {
  autoCancelAt: string;
  isCompletionAssignedOnly: boolean;
  canEdit: boolean;
  save: WithKey<
    (input: {
      autoCancelAt: string;
      isCompletionAssignedOnly: boolean;
    }) => Promise<JobsResult<{ autoCancelAt: string }>>
  >;
}) {
  const [time, setTime] = useState(formatTimeOfDay(autoCancelAt));
  const [assignedOnly, setAssignedOnly] = useState(isCompletionAssignedOnly);
  const [errors, setErrors] = useState<JobsErrorKey[]>([]);
  const [saved, setSaved] = useState(false);
  const [busy, setBusy] = useState(false);
  const parsed = parseTimeOfDay(time);

  const submit = async () => {
    setBusy(true);
    setErrors([]);
    setSaved(false);
    const r = await keyed(save)({ autoCancelAt: time, isCompletionAssignedOnly: assignedOnly });
    setBusy(false);
    if (!r.ok) setErrors(r.errors);
    else {
      setTime(formatTimeOfDay(r.data.autoCancelAt));
      setSaved(true);
    }
  };

  return (
    <div className="app-stack">
      <PageHeader title={t("jobs.settings.title")} breadcrumbs={[t("settings.nav.group")]} />
      <section className="jobs-panel">
        <h2 className="jobs-panel__title">{t("jobs.settings.autoCancelTitle")}</h2>
        <p className="jobs-muted">{t("jobs.settings.autoCancelHelp")}</p>
        <Field
          label={t("jobs.settings.autoCancelAt")}
          hint={
            parsed
              ? t("jobs.settings.autoCancelReads", { time: formatTimeOfDay(parsed) })
              : t("jobs.settings.autoCancelHint")
          }
          error={time.trim() && !parsed ? t("jobs.settings.timeInvalid") : undefined}
        >
          <Input
            value={time}
            disabled={!canEdit}
            maxLength={20}
            onChange={(e) => setTime(e.target.value)}
          />
        </Field>
      </section>
      <section className="jobs-panel">
        <h2 className="jobs-panel__title">{t("jobs.settings.completionTitle")}</h2>
        <Toggle
          checked={assignedOnly}
          disabled={!canEdit}
          onChange={setAssignedOnly}
          label={t("jobs.settings.assignedOnly")}
          hint={t("jobs.settings.assignedOnlyHint")}
        />
        <p className="jobs-muted">{t("jobs.settings.driversNote")}</p>
      </section>
      <ErrorList errors={errors} />
      {saved ? (
        <p className="jobs-notice" role="status">
          {t("jobs.settings.saved")}
        </p>
      ) : null}
      {canEdit ? (
        <div className="jobs-actions">
          <Button variant="primary" disabled={busy || !parsed} onClick={() => void submit()}>
            {t("jobs.common.save")}
          </Button>
        </div>
      ) : (
        <p className="jobs-muted">{t("jobs.settings.ownerOnly")}</p>
      )}
    </div>
  );
}
