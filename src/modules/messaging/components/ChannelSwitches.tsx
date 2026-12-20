"use client";
import { keyed } from "@/core/idempotency/keyed";
import type { WithKey } from "@/core/idempotency/keyed";

import { useState } from "react";
import { SavedSignal, Toggle } from "@/core/ui";
import { t } from "@/core/i18n";
import type { MessagingResult } from "../model";

type Save = (isPushOn: boolean) => Promise<MessagingResult<{ is_push_on: boolean }>>;

/**
 * The company's notification channels (standard 11). In the app is always on and cannot be
 * switched; browser push is the Owner's switch (the database refuses anyone else).
 */
export function ChannelSwitches({
  initialPush,
  disabled,
  save,
}: {
  initialPush: boolean;
  disabled?: boolean;
  save: WithKey<Save>;
}) {
  const [push, setPush] = useState(initialPush);
  const [busy, setBusy] = useState(false);
  const [note, setNote] = useState<"saved" | "failed" | null>(null);
  const change = async (next: boolean) => {
    setBusy(true);
    setNote(null);
    const r = await keyed(save)(next).catch(() => ({ ok: false as const, errors: [] }));
    setBusy(false);
    if (r.ok) {
      setPush(r.data.is_push_on);
      setNote("saved");
    } else setNote("failed");
  };
  return (
    <div style={{ display: "grid", gap: "var(--space-3)" }}>
      <Toggle
        checked
        disabled
        onChange={() => undefined}
        label={t("messaging.channels.inApp")}
        hint={t("messaging.channels.inAppHint")}
      />
      <Toggle
        checked={push}
        disabled={disabled || busy}
        onChange={(next) => void change(next)}
        label={t("messaging.channels.push")}
        hint={t("messaging.channels.pushHint")}
      />
      <p role="status" aria-live="polite">
        {/* "Saved." is the green tick (heard by screen readers); other news stays in words. */}
        {note === "saved" ? (
          <span className="hd-sr-only">{t("messaging.channels.saved")}</span>
        ) : note ? (
          t(`messaging.channels.${note}`)
        ) : null}
      </p>
      <SavedSignal show={note === "saved"} quiet />
    </div>
  );
}
