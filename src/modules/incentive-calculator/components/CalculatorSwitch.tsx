"use client";
import { keyed } from "@/core/idempotency/keyed";
import type { WithKey } from "@/core/idempotency/keyed";

import { useState } from "react";
import { SavedSignal, Toggle } from "@/core/ui";
import { t } from "@/core/i18n";
import type { CalcResult } from "../model";
import "./calculator.css";

/** The company switch: staff can (or cannot) open the incentive calculator. Owner only. */
export function CalculatorSwitch({
  initial,
  disabled,
  save,
}: {
  initial: boolean;
  disabled?: boolean;
  save: WithKey<(on: boolean) => Promise<CalcResult<{ is_on: boolean }>>>;
}) {
  const [on, setOn] = useState(initial);
  const [busy, setBusy] = useState(false);
  const [note, setNote] = useState<"saved" | "failed" | null>(null);

  const change = async (next: boolean) => {
    setBusy(true);
    setNote(null);
    const r = await keyed(
      save,
      "CalculatorSwitch.save",
    )(next).catch(() => ({
      ok: false as const,
      errors: ["failed" as const],
    }));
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
        label={t("incentiveCalculator.settings.label")}
        hint={t("incentiveCalculator.settings.hint")}
      />
      <p className="ic-muted ic-small" role="status" aria-live="polite">
        {/* "Saved." is the green tick (heard by screen readers); other news stays in words. */}
        {note === "saved" ? (
          <span className="hd-sr-only">{t("incentiveCalculator.settings.saved")}</span>
        ) : note ? (
          t(`incentiveCalculator.settings.${note}`)
        ) : null}
      </p>
      <SavedSignal show={note === "saved"} quiet />
    </div>
  );
}
