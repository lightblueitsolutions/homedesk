"use client";

import { useState } from "react";
import { SectionSave, Toggle } from "@/core/ui";
import { t } from "@/core/i18n";
import { MoneyErrors, useAction } from "@/modules/money/components/shared";
import type { MoneyResult } from "@/modules/money/model";

/**
 * The company's switch for comparing bill photos with the typed amount (DL-5741): off at the start.
 * The Super Admin sets it; the database checks that again.
 */
export function BillPhotoCheckPanel({
  isOn,
  canEdit,
  save,
}: {
  isOn: boolean;
  canEdit: boolean;
  save: (isOn: boolean) => Promise<MoneyResult<{ isOn: boolean }>>;
}) {
  const [on, setOn] = useState(isOn);
  const [stored, setStored] = useState(isOn);
  const [saved, setSaved] = useState(false);
  const { busy, errors, run } = useAction(false);
  return (
    <section className="jobs-panel">
      <h2 className="jobs-panel__title">{t("jobs.settings.photoCheckTitle")}</h2>
      <p className="jobs-muted">{t("jobs.settings.photoCheckHelp")}</p>
      <Toggle
        checked={on}
        disabled={!canEdit || busy}
        onChange={(next) => {
          setSaved(false);
          setOn(next);
        }}
        label={t("jobs.settings.photoCheckOn")}
        hint={t("jobs.settings.photoCheckOnHint")}
      />
      {canEdit ? (
        <SectionSave
          label={t("jobs.settings.photoCheckSave")}
          onSave={() =>
            void run(() => save(on)).then((r) => {
              if (!r) return;
              setStored(r.isOn);
              setSaved(true);
            })
          }
          busy={busy}
          saved={saved}
          dirty={on !== stored}
          errors={<MoneyErrors errors={errors} />}
        />
      ) : null}
    </section>
  );
}
