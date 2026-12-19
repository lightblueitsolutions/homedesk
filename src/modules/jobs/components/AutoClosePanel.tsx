"use client";

import { useState } from "react";
import { keyed, type WithKey } from "@/core/idempotency/keyed";
import { ActionButton, Input, Toggle } from "@/core/ui";
import { t } from "@/core/i18n";
import { Field } from "@/modules/customers/components/Field";
import { formatTimeOfDay, parseTimeOfDay, type JobsErrorKey, type JobsResult } from "../model";
import { ErrorList } from "./ErrorList";

/**
 * Auto-close orders (Ibrahim, 10 Dec 2026, DL-2520): a company switch, off by default, and the
 * time of day (company time zone) at which still-open orders are completed by themselves. The
 * same rules as a person's completion apply; orders a rule stops stay open.
 */
export function AutoClosePanel({
  isOn,
  at,
  canEdit,
  save,
}: {
  isOn: boolean;
  at: string;
  canEdit: boolean;
  save: WithKey<(input: { isOn: boolean; at: string }) => Promise<JobsResult<{ at: string }>>>;
}) {
  const [on, setOn] = useState(isOn);
  const [time, setTime] = useState(formatTimeOfDay(at));
  const [errors, setErrors] = useState<JobsErrorKey[]>([]);
  const [saved, setSaved] = useState(false);
  const [busy, setBusy] = useState(false);
  const parsed = parseTimeOfDay(time);

  const submit = async () => {
    setBusy(true);
    setErrors([]);
    setSaved(false);
    const r = await keyed(save)({ isOn: on, at: time });
    setBusy(false);
    if (!r.ok) setErrors(r.errors);
    else {
      setTime(formatTimeOfDay(r.data.at));
      setSaved(true);
    }
  };

  return (
    <section className="jobs-panel">
      <h2 className="jobs-panel__title">{t("jobs.settings.autoCloseTitle")}</h2>
      <p className="jobs-muted">{t("jobs.settings.autoCloseHelp")}</p>
      <Toggle
        checked={on}
        disabled={!canEdit}
        onChange={setOn}
        label={t("jobs.settings.autoCloseOn")}
        hint={t("jobs.settings.autoCloseOnHint")}
      />
      <Field
        label={t("jobs.settings.autoCloseAt")}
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
      <ErrorList errors={errors} />
      {saved ? (
        <p className="jobs-notice" role="status">
          {t("jobs.settings.saved")}
        </p>
      ) : null}
      {canEdit ? (
        <div className="jobs-actions">
          <ActionButton
            doneLabel={false}
            variant="primary"
            disabled={busy || !parsed}
            onAction={() => submit()}
          >
            {t("jobs.settings.autoCloseSave")}
          </ActionButton>
        </div>
      ) : null}
    </section>
  );
}
