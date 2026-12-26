"use client";

import { useState } from "react";
import { ActionButton, Input } from "@/core/ui";
import { t } from "@/core/i18n";
import { keyedAnswer, type WithKey } from "@/core/idempotency/keyed";
import { Field } from "@/modules/customers/components/Field";
import type { RecurringErrorKey, RecurringResult } from "../model";
import { RecurringErrors } from "./parts";

/** How long a recurring order may run before the customer is asked again. The Owner sets it. */
export function MaxMonthsPanel({
  months,
  canEdit,
  save,
}: {
  months: number;
  canEdit: boolean;
  save: WithKey<(months: number) => Promise<RecurringResult<{ months: number }>>>;
}) {
  const [value, setValue] = useState(String(months));
  const [saved, setSaved] = useState(false);
  const [errors, setErrors] = useState<RecurringErrorKey[]>([]);
  return (
    <section className="jobs-panel">
      <h2 className="jobs-panel__title">{t("recurring.settings.title")}</h2>
      <p className="jobs-muted">{t("recurring.settings.hint")}</p>
      <Field label={t("recurring.settings.maxMonths")} hint={t("recurring.settings.maxMonthsHint")}>
        <Input
          type="number"
          inputMode="numeric"
          min={1}
          max={60}
          value={value}
          disabled={!canEdit}
          onChange={(e) => {
            setSaved(false);
            setValue(e.target.value);
          }}
        />
      </Field>
      <RecurringErrors errors={errors} />
      {canEdit ? (
        <div className="jobs-actions">
          <ActionButton
            done={saved}
            variant="primary"
            onAction={async () => {
              setErrors([]);
              const n = Number(value);
              if (!value.trim() || !Number.isInteger(n) || n < 1 || n > 60)
                return setErrors(["months_invalid"]);
              const r = await keyedAnswer(save, "MaxMonthsPanel.save")(n);
              if (!r.ok) return setErrors(r.errors);
              setSaved(true);
            }}
          >
            {t("recurring.settings.save")}
          </ActionButton>
        </div>
      ) : null}
    </section>
  );
}
