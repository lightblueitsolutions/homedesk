"use client";
import { keyed } from "@/core/idempotency/keyed";
import type { WithKey } from "@/core/idempotency/keyed";

import { useState } from "react";
import { SavedSignal, Toggle } from "@/core/ui";
import { t } from "@/core/i18n";

type Save = (
  on: boolean,
) => Promise<{ ok: true; data: { is_on: boolean } } | { ok: false; error: string }>;

/** The company switch for offline mode. Owner only (the database refuses anyone else). */
export function OfflineSwitch({
  initial,
  disabled,
  save,
}: {
  initial: boolean;
  disabled?: boolean;
  save: WithKey<Save>;
}) {
  const [on, setOn] = useState(initial);
  const [busy, setBusy] = useState(false);
  const [note, setNote] = useState<"saved" | "failed" | null>(null);
  const change = async (next: boolean) => {
    setBusy(true);
    setNote(null);
    const r = await keyed(
      save,
      "OfflineSwitch.save",
    )(next).catch(() => ({ ok: false as const, error: "failed" }));
    setBusy(false);
    if (r.ok) {
      setOn(r.data.is_on);
      setNote("saved");
    } else setNote("failed");
  };
  return (
    <div>
      <Toggle
        checked={on}
        disabled={disabled || busy}
        onChange={change}
        label={t("offline.settings.label")}
        hint={t("offline.settings.hint")}
      />
      <p role="status" aria-live="polite">
        {/* "Saved." is the green tick (heard by screen readers); other news stays in words. */}
        {note === "saved" ? (
          <span className="hd-sr-only">{t("offline.settings.saved")}</span>
        ) : note ? (
          t(`offline.settings.${note}`)
        ) : null}
      </p>
      <SavedSignal show={note === "saved"} quiet />
    </div>
  );
}
