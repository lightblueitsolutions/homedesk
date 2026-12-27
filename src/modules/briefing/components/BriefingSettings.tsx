"use client";

import { useState } from "react";
import { keyed, type WithKey } from "@/core/idempotency/keyed";
import { ActionButton, Card, Input, Toggle } from "@/core/ui";
import { t } from "@/core/i18n";
import { Field } from "@/modules/customers/components/Field";
import { formatTimeOfDay, parseTimeOfDay } from "@/modules/jobs/model";
import { isMorning, type BriefingError, type SaveAnswer } from "../model";

/** On or off, and the time of day by the company's own clock. Only the Owner changes it. */
export function BriefingSettings({
  isOn,
  at,
  canEdit,
  save,
}: {
  isOn: boolean;
  at: string;
  canEdit: boolean;
  save: WithKey<(input: { isOn: boolean; at: string }) => Promise<SaveAnswer>>;
}) {
  const [on, setOn] = useState(isOn);
  const [time, setTime] = useState(formatTimeOfDay(at));
  const [error, setError] = useState<BriefingError | null>(null);
  const [saved, setSaved] = useState(false);
  const [busy, setBusy] = useState(false);
  const parsed = parseTimeOfDay(time);
  const wrong = time.trim() && !parsed ? "value_invalid" : null;
  const early = parsed && !isMorning(parsed) ? "briefing_time_invalid" : null;
  const problem = wrong ?? early;

  const submit = async () => {
    setBusy(true);
    setError(null);
    setSaved(false);
    const r = await keyed(
      save,
      "BriefingSettings.save",
    )({ isOn: on, at: time }).catch(() => ({ ok: false, error: "failed" }) as const);
    setBusy(false);
    if (!r.ok) setError(r.error);
    else {
      setTime(formatTimeOfDay(r.data.at));
      setSaved(true);
    }
  };

  return (
    <Card
      title={t("briefing.settings.title")}
      subtitle={canEdit ? undefined : t("briefing.settings.ownerOnly")}
    >
      <p>{t("briefing.settings.intro")}</p>
      <Toggle
        checked={on}
        disabled={!canEdit}
        onChange={(next) => {
          setOn(next);
          setSaved(false);
        }}
        label={t("briefing.settings.on")}
        hint={t("briefing.settings.onHint")}
      />
      <Field
        label={t("briefing.settings.at")}
        hint={t("briefing.settings.atHint")}
        error={problem ? t(`briefing.errors.${problem}`) : undefined}
      >
        <Input
          value={time}
          disabled={!canEdit}
          maxLength={20}
          onChange={(e) => {
            setTime(e.target.value);
            setSaved(false);
          }}
        />
      </Field>
      {error ? <p role="alert">{t(`briefing.errors.${error}`)}</p> : null}
      {canEdit ? (
        <ActionButton
          done={saved}
          variant="primary"
          disabled={busy || !parsed || Boolean(problem)}
          onAction={() => submit()}
        >
          {t("briefing.settings.save")}
        </ActionButton>
      ) : null}
    </Card>
  );
}
