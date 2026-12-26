"use client";

import { useState } from "react";
import { Toggle } from "@/core/ui";
import { t } from "@/core/i18n";
import { keyed } from "@/core/idempotency/keyed";
import type { AdminResult } from "@/modules/access/admin-model";

/**
 * My profile: a phone alert for every new order, not only for a pending lead (DL-5932). Off until
 * the person switches it on; it rings on the devices where push is on.
 */
export function NewOrderAlertToggle({
  initial,
  save,
}: {
  initial: boolean;
  save: (on: boolean, requestKey: string) => Promise<AdminResult<{ on: boolean }>>;
}) {
  const [on, setOn] = useState(initial);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);
  async function change(next: boolean) {
    setBusy(true);
    setError(null);
    const res = await keyed(save, "NewOrderAlertToggle.save")(next).catch(() => null);
    setBusy(false);
    if (res?.ok) setOn(res.data.on);
    else setError(t(`access.admin.errors.${res?.errors[0] ?? "failed"}`));
  }
  return (
    <>
      <Toggle
        checked={on}
        disabled={busy}
        onChange={(next) => void change(next)}
        label={t("messaging.push.newOrders")}
        hint={t("messaging.push.newOrdersHint")}
      />
      {error ? (
        <p className="auth-error" role="alert">
          {error}
        </p>
      ) : null}
    </>
  );
}
