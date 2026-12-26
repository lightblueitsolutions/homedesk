"use client";

import { useState } from "react";
import { ActionButton, Input } from "@/core/ui";
import { t } from "@/core/i18n";
import { Field } from "@/modules/customers/components/Field";
import { MoneyErrors, useAction } from "@/modules/money/components/shared";
import type { MoneyResult } from "@/modules/money/model";
import { useFormats } from "@/core/regional/RegionalProvider";
import { parseTimeOfDay } from "../model";

/**
 * When the people in charge are told that yesterday was not closed (DL-5726): a time of day in the
 * company's time zone. The Owner sets it; the database checks that again.
 */
export function DayCloseAlertPanel({
  at,
  canEdit,
  save,
}: {
  at: string;
  canEdit: boolean;
  save: (at: string) => Promise<MoneyResult<{ at: string }>>;
}) {
  const formats = useFormats();
  const [time, setTime] = useState(formats.clock(at));
  const [saved, setSaved] = useState(false);
  const { busy, errors, run } = useAction(false);
  const parsed = parseTimeOfDay(time);
  return (
    <section className="jobs-panel">
      <h2 className="jobs-panel__title">{t("jobs.settings.closeAlertTitle")}</h2>
      <p className="jobs-muted">{t("jobs.settings.closeAlertHelp")}</p>
      <Field
        label={t("jobs.settings.closeAlertAt")}
        hint={
          parsed
            ? t("jobs.settings.autoCancelReads", { time: formats.clock(parsed) })
            : t("jobs.settings.autoCancelHint")
        }
        error={time.trim() && !parsed ? t("jobs.settings.timeInvalid") : undefined}
      >
        <Input
          value={time}
          disabled={!canEdit}
          maxLength={20}
          onChange={(e) => {
            setSaved(false);
            setTime(e.target.value);
          }}
        />
      </Field>
      <MoneyErrors errors={errors} />
      {canEdit ? (
        <div className="jobs-actions">
          <ActionButton
            done={saved}
            variant="primary"
            busy={busy}
            disabled={!parsed}
            onAction={() =>
              run(() => save(time)).then((r) => {
                if (!r) return;
                setTime(formats.clock(r.at));
                setSaved(true);
              })
            }
          >
            {t("jobs.settings.closeAlertSave")}
          </ActionButton>
        </div>
      ) : null}
    </section>
  );
}
