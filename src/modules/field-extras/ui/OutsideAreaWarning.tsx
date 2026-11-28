"use client";

import { useState } from "react";
import { Button, Input } from "@/core/ui";
import { t } from "@/core/i18n";
import { Field } from "@/modules/customers/components/Field";
import "./field-extras.css";

/**
 * First entry (Phase 3 section 12): the address's pin code is not on the branch's list. It warns
 * and lets staff go on with a reason, which is kept in the order's history.
 */
export function OutsideAreaWarning({
  pin,
  busy,
  onBack,
  onContinue,
}: {
  pin: string;
  busy: boolean;
  onBack: () => void;
  onContinue: (reason: string) => void;
}) {
  const [reason, setReason] = useState("");
  return (
    <section className="fx-panel" role="alert" aria-labelledby="fx-outside-title">
      <h2 id="fx-outside-title" className="fx-title">
        {t("fieldExtras.outside.title")}
      </h2>
      <p>{t("fieldExtras.outside.body", { pin })}</p>
      <Field
        label={t("fieldExtras.outside.reason")}
        hint={t("fieldExtras.outside.reasonHint")}
        required
      >
        <Input value={reason} maxLength={300} onChange={(e) => setReason(e.target.value)} />
      </Field>
      <div className="fx-row">
        <Button variant="ghost" onClick={onBack}>
          {t("fieldExtras.outside.back")}
        </Button>
        <Button
          variant="primary"
          disabled={busy || !reason.trim()}
          onClick={() => onContinue(reason.trim())}
        >
          {t("fieldExtras.outside.continue")}
        </Button>
      </div>
    </section>
  );
}
