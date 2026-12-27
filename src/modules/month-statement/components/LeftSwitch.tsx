"use client";

import { useState } from "react";
import { useRouter } from "next/navigation";
import { keyed, type WithKey } from "@/core/idempotency/keyed";
import { Card, Toggle } from "@/core/ui";
import { t } from "@/core/i18n";
import type { SaveAnswer, StatementError } from "../model";

/** The Owner shows or hides "what is left" for the whole company, at the place where it stands. */
export function LeftSwitch({
  isShown,
  save,
}: {
  isShown: boolean;
  save: WithKey<(input: { isShown: boolean }) => Promise<SaveAnswer>>;
}) {
  const router = useRouter();
  const [on, setOn] = useState(isShown);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<StatementError | null>(null);
  const change = async (next: boolean) => {
    setBusy(true);
    setError(null);
    setOn(next);
    const r = await keyed(
      save,
      "LeftSwitch.save",
    )({ isShown: next }).catch(() => ({ ok: false, error: "failed" }) as const);
    setBusy(false);
    if (r.ok) router.refresh();
    else {
      setOn(!next);
      setError(r.error);
    }
  };
  return (
    <Card>
      <Toggle
        checked={on}
        disabled={busy}
        onChange={(next) => void change(next)}
        label={t("monthStatement.settings.title")}
        hint={t("monthStatement.settings.hint")}
      />
      {error ? <p role="alert">{t(`monthStatement.errors.${error}`)}</p> : null}
    </Card>
  );
}
