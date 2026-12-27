"use client";
import { keyedAnswer } from "@/core/idempotency/keyed";
import type { WithKey } from "@/core/idempotency/keyed";

import { useState } from "react";
import { Input, PageHeader, SectionSave, Toggle } from "@/core/ui";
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
  // What the server holds now: each section saves on its own over these (DL-4722).
  const [base, setBase] = useState({
    time: formatTimeOfDay(autoCancelAt),
    assignedOnly: isCompletionAssignedOnly,
  });
  type Sec = "time" | "completion";
  const [status, setStatus] = useState<
    Record<Sec, { busy: boolean; saved: boolean; errors: JobsErrorKey[] }>
  >({
    time: { busy: false, saved: false, errors: [] },
    completion: { busy: false, saved: false, errors: [] },
  });
  const setOne = (id: Sec, next: Partial<(typeof status)[Sec]>) =>
    setStatus((st) => ({ ...st, [id]: { ...st[id], ...next } }));
  const parsed = parseTimeOfDay(time);

  const submit = async (id: Sec) => {
    setOne(id, { busy: true, saved: false, errors: [] });
    const sendTime = id === "time" ? time : base.time;
    const sendAssigned = id === "completion" ? assignedOnly : base.assignedOnly;
    const r = await keyedAnswer(
      save,
      "JobSettingsScreen.save",
    )({
      autoCancelAt: sendTime,
      isCompletionAssignedOnly: sendAssigned,
    });
    if (!r.ok) setOne(id, { busy: false, errors: r.errors });
    else {
      const savedTime = formatTimeOfDay(r.data.autoCancelAt);
      if (id === "time") setTime(savedTime);
      setBase({ time: savedTime, assignedOnly: sendAssigned });
      setOne(id, { busy: false, saved: true });
    }
  };
  const saveRow = (id: Sec) =>
    canEdit ? (
      <SectionSave
        label={t(`jobs.settings.saveSection.${id}`)}
        onSave={() => void submit(id)}
        busy={status[id].busy}
        saved={status[id].saved}
        dirty={id === "time" ? time !== base.time : assignedOnly !== base.assignedOnly}
        disabled={id === "time" && !parsed}
        errors={<ErrorList errors={status[id].errors} />}
      />
    ) : null;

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
        {saveRow("time")}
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
        {saveRow("completion")}
      </section>
      {canEdit ? null : <p className="jobs-muted">{t("jobs.settings.ownerOnly")}</p>}
    </div>
  );
}
