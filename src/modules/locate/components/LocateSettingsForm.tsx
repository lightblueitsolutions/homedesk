"use client";

import { useState } from "react";
import { ActionButton, Field, Input, SavedSignal, Toggle } from "@/core/ui";
import { t } from "@/core/i18n";
import type { LocateErrorKey, LocateSettings } from "../model";
import { postLocate } from "./client";
import "./locate.css";

/**
 * The company's location-link settings (DL-1206): the on/off switch, how many hours a link works,
 * and how many times one link may save a location. Everyone with "Manage settings" sees them; only
 * the Owner changes them (the database checks again).
 */
export function LocateSettingsForm({
  initial,
  canEdit,
}: {
  initial: LocateSettings;
  canEdit: boolean;
}) {
  const [on, setOn] = useState(initial.on);
  const [hours, setHours] = useState(String(initial.hours));
  const [uses, setUses] = useState(String(initial.uses));
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<LocateErrorKey | null>(null);
  const [saved, setSaved] = useState(false);

  const h = Number(hours);
  const u = Number(uses);
  const hoursBad = !Number.isInteger(h) || h < 1 || h > 168;
  const usesBad = !Number.isInteger(u) || u < 1 || u > 5;

  const save = async () => {
    if (hoursBad || usesBad) return;
    setBusy(true);
    setError(null);
    setSaved(false);
    const r = await postLocate("save_settings", { on, hours: h, uses: u });
    setBusy(false);
    if (r.ok) setSaved(true);
    else setError(r.error);
  };

  return (
    <div className="locate-settings">
      <Toggle
        checked={on}
        disabled={!canEdit || busy}
        onChange={setOn}
        label={t("locate.settings.onLabel")}
        hint={t("locate.settings.onHint")}
      />
      <div className="locate-settings__grid">
        <Field
          id="locate-hours"
          label={t("locate.settings.hours")}
          hint={t("locate.settings.hoursHint")}
          error={hoursBad ? t("locate.settings.hoursBad") : undefined}
        >
          <Input
            id="locate-hours"
            type="number"
            inputMode="numeric"
            min={1}
            max={168}
            value={hours}
            disabled={!canEdit || busy}
            onChange={(e) => setHours(e.target.value)}
          />
        </Field>
        <Field
          id="locate-uses"
          label={t("locate.settings.uses")}
          hint={t("locate.settings.usesHint")}
          error={usesBad ? t("locate.settings.usesBad") : undefined}
        >
          <Input
            id="locate-uses"
            type="number"
            inputMode="numeric"
            min={1}
            max={5}
            value={uses}
            disabled={!canEdit || busy}
            onChange={(e) => setUses(e.target.value)}
          />
        </Field>
      </div>
      {canEdit ? (
        <div className="locate-row">
          <ActionButton
            doneLabel={false}
            type="button"
            variant="primary"
            disabled={busy || hoursBad || usesBad}
            onAction={() => save()}
          >
            {t("locate.settings.save")}
          </ActionButton>
        </div>
      ) : null}
      <p className="locate-status" role="status" aria-live="polite">
        {error ? (
          <span className="locate-error">{t(`locate.errors.${error}`)}</span>
        ) : saved ? (
          <span className="hd-sr-only">{t("locate.settings.saved")}</span>
        ) : null}
        <SavedSignal show={saved && !error} quiet />
      </p>
    </div>
  );
}
