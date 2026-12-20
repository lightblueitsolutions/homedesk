"use client";

import { useState } from "react";
import { SavedSignal, Toggle } from "@/core/ui";
import { t } from "@/core/i18n";
import { postField } from "./client";
import "./field.css";

/**
 * One saved on/off switch for location history (DL-086). `kind` "consent" is the person's own
 * agreement on their profile; "history_setting" is the company switch (Owner only). The database
 * deletes the saved routes straight away when either is turned off.
 */
export function HistorySwitch({
  kind,
  initial,
  disabled,
  label,
  hint,
}: {
  kind: "consent" | "history_setting";
  initial: boolean;
  disabled?: boolean;
  label: string;
  hint: string;
}) {
  const [on, setOn] = useState(initial);
  const [busy, setBusy] = useState(false);
  const [note, setNote] = useState<"saved" | "failed" | "notAllowed" | null>(null);

  const change = async (next: boolean) => {
    setBusy(true);
    setNote(null);
    const r = await postField(kind, { on: next });
    setBusy(false);
    if (r.ok) {
      setOn(next);
      setNote("saved");
    } else setNote(r.error === "not_allowed" ? "notAllowed" : "failed");
  };

  return (
    <div>
      <Toggle
        checked={on}
        disabled={disabled || busy}
        onChange={change}
        label={label}
        hint={hint}
      />
      <p className="field-hint" role="status" aria-live="polite">
        {/* "Saved." is the green tick (heard by screen readers); other news stays in words. */}
        {note === "saved" ? (
          <span className="hd-sr-only">{t("field.history.saved")}</span>
        ) : note ? (
          t(`field.history.${note}`)
        ) : null}
      </p>
      <SavedSignal show={note === "saved"} quiet />
    </div>
  );
}
