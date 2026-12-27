"use client";

import { useRouter } from "next/navigation";
import { useState } from "react";
import { Input, SectionSave, Toggle } from "@/core/ui";
import { t } from "@/core/i18n";
import { keyedAnswer, type WithKey } from "@/core/idempotency/keyed";
import { Field } from "@/modules/customers/components/Field";
import {
  isLapseDays,
  LAPSE_DAYS_RANGE,
  type LeadsErrorKey,
  type LeadsResult,
  type WinBackSettings,
} from "../model";
import { LeadsErrors } from "./LeadsErrors";

/** The Owner's rule of the win-back list: after how many days, and one list or one per workspace. */
export function WinBackSettingsScreen({
  initial,
  save,
}: {
  initial: WinBackSettings;
  save: WithKey<(input: WinBackSettings) => Promise<LeadsResult>>;
}) {
  const router = useRouter();
  const [stored, setStored] = useState(initial);
  const [days, setDays] = useState(String(initial.lapseDays));
  const [each, setEach] = useState(initial.perWorkspace);
  const [errors, setErrors] = useState<LeadsErrorKey[]>([]);
  const [busy, setBusy] = useState(false);
  const [saved, setSaved] = useState(false);
  const typed = /^\d+$/.test(days.trim()) ? Number(days.trim()) : Number.NaN;

  const submit = async () => {
    setSaved(false);
    if (!isLapseDays(typed)) return setErrors(["lapse_days_invalid"]);
    setErrors([]);
    setBusy(true);
    const next = { lapseDays: typed, perWorkspace: each };
    const r = await keyedAnswer(save, "WinBackSettingsScreen.save")(next);
    setBusy(false);
    if (!r.ok) return setErrors(r.errors);
    setStored(next);
    setSaved(true);
    router.refresh();
  };

  return (
    <div className="leads leads--settings">
      <header>
        <h1 className="leads-h2">{t("leads.winBack.settings.title")}</h1>
        <p className="leads-muted">{t("leads.winBack.settings.hint")}</p>
      </header>
      <form
        className="leads-outcomes"
        aria-label={t("leads.winBack.settings.title")}
        onSubmit={(e) => {
          e.preventDefault();
          void submit();
        }}
      >
        <Field
          label={t("leads.winBack.settings.days")}
          hint={t("leads.winBack.settings.daysHint", {
            min: LAPSE_DAYS_RANGE[0],
            max: LAPSE_DAYS_RANGE[1],
          })}
        >
          <Input
            inputMode="numeric"
            value={days}
            maxLength={3}
            onChange={(e) => setDays(e.target.value)}
          />
        </Field>
        <Toggle
          label={t("leads.winBack.settings.each")}
          hint={t("leads.winBack.settings.eachHint")}
          checked={each}
          onChange={setEach}
        />
        <p className="leads-muted">{t("leads.winBack.settings.from")}</p>
        <SectionSave
          submit
          label={t("leads.winBack.settings.save")}
          busy={busy}
          saved={saved}
          dirty={typed !== stored.lapseDays || each !== stored.perWorkspace}
          errors={errors.length ? <LeadsErrors errors={errors} /> : null}
        />
      </form>
    </div>
  );
}
