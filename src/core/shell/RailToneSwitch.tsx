"use client";
import { keyed } from "@/core/idempotency/keyed";
import type { WithKey } from "@/core/idempotency/keyed";

import { useRouter } from "next/navigation";
import { useState, type ReactNode } from "react";
import { Toggle } from "@/core/ui";
import { t } from "@/core/i18n";

/**
 * My profile: "Light left menu" on or off, for this person on every device (DL-325).
 * `chip` (Settings page only, DL-2240) draws it as a Settings row: name and line on the left, the
 * chip saying who it is for, then the switch.
 */
export function RailToneSwitch({
  initial,
  save,
  chip,
}: {
  initial: "dark" | "light";
  save: WithKey<(tone: "dark" | "light") => Promise<boolean>>;
  chip?: ReactNode;
}) {
  const router = useRouter();
  const [light, setLight] = useState(initial === "light");
  const [busy, setBusy] = useState(false);
  const [failed, setFailed] = useState(false);
  const change = async (on: boolean) => {
    setBusy(true);
    setFailed(false);
    setLight(on);
    const ok = await keyed(save, "RailToneSwitch.save")(on ? "light" : "dark").catch(() => false);
    setBusy(false);
    if (!ok) {
      setLight(!on);
      setFailed(true);
      return;
    }
    router.refresh();
  };
  const failedNote = failed ? (
    <p role="alert" className="app-rail-tone-error">
      {t("shell.railTone.failed")}
    </p>
  ) : null;
  if (chip) {
    return (
      <div className="shp-row">
        <span className="shp-row__text">
          <span className="shp-row__label">{t("shell.railTone.label")}</span>
          <span className="shp-row__desc">{t("shell.railTone.hint")}</span>
          {failedNote}
        </span>
        {chip}
        <Toggle
          checked={light}
          disabled={busy}
          onChange={(on) => void change(on)}
          ariaLabel={t("shell.railTone.label")}
        />
      </div>
    );
  }
  return (
    <div className="app-stack">
      <Toggle
        checked={light}
        disabled={busy}
        onChange={(on) => void change(on)}
        label={t("shell.railTone.label")}
        hint={t("shell.railTone.hint")}
      />
      {failedNote}
    </div>
  );
}
