"use client";
import { keyed } from "@/core/idempotency/keyed";
import type { WithKey } from "@/core/idempotency/keyed";

import { useState } from "react";
import { ActionButton, Toggle } from "@/core/ui";
import { t } from "@/core/i18n";
import type { SmsOptionError, SmsOptionResult, SmsSwitches } from "../model";
import { SmsOptionErrors } from "./Errors";
import "./sms-options.css";

/**
 * The Owner's SMS options (Phase 3 section 14), on the SMS page under Settings, Customers and
 * messages. Three switches; the cancel code is the third choice of Cancellation control in Company
 * settings, so it is only pointed to here.
 */
export function SmsOptionsPanel({
  initial,
  save,
}: {
  initial: SmsSwitches;
  save: WithKey<(input: SmsSwitches) => Promise<SmsOptionResult<unknown>>>;
}) {
  const [v, setV] = useState<SmsSwitches>(initial);
  const [busy, setBusy] = useState(false);
  const [saved, setSaved] = useState(false);
  const [errors, setErrors] = useState<SmsOptionError[]>([]);
  const set = (k: keyof SmsSwitches) => (next: boolean) => {
    setSaved(false);
    setV((old) => ({ ...old, [k]: next }));
  };
  const submit = async () => {
    setBusy(true);
    setErrors([]);
    const r = await keyed(save)(v);
    setBusy(false);
    if (r.ok) setSaved(true);
    else setErrors(r.errors);
  };
  return (
    <section className="smsopt-panel" aria-labelledby="smsopt-title">
      <h2 id="smsopt-title" className="smsopt-panel__title">
        {t("smsOptions.settings.title")}
      </h2>
      <p className="smsopt-muted">{t("smsOptions.settings.intro")}</p>
      <Toggle
        label={t("smsOptions.settings.ratingLink")}
        hint={t("smsOptions.settings.ratingLinkHint")}
        checked={v.ratingLinkBySms}
        onChange={set("ratingLinkBySms")}
      />
      <Toggle
        label={t("smsOptions.settings.trackingLink")}
        hint={t("smsOptions.settings.trackingLinkHint")}
        checked={v.trackingLinkBySms}
        onChange={set("trackingLinkBySms")}
      />
      <Toggle
        label={t("smsOptions.settings.mobileCode")}
        hint={t("smsOptions.settings.mobileCodeHint")}
        checked={v.mobileChangeCode}
        onChange={set("mobileChangeCode")}
      />
      <p className="smsopt-muted">{t("smsOptions.settings.cancelNote")}</p>
      <SmsOptionErrors errors={errors} />
      {saved ? (
        <p className="smsopt-ok" role="status">
          {t("smsOptions.settings.saved")}
        </p>
      ) : null}
      <div className="smsopt-actions">
        <ActionButton doneLabel={false} variant="primary" disabled={busy} onAction={() => submit()}>
          {t("smsOptions.settings.save")}
        </ActionButton>
      </div>
    </section>
  );
}
