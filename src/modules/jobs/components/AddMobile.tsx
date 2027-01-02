"use client";

import { useState } from "react";
import { ActionButton } from "@/core/ui";
import { t } from "@/core/i18n";
import { isValidPhone } from "@/core/phone";
import { PhoneInput } from "@/core/phone/PhoneInput";
import { Field } from "@/modules/customers/components/Field";

export function AddMobile({
  busy,
  onSave,
  countryCode,
}: {
  busy: boolean;
  onSave: (mobile: string) => Promise<unknown> | void;
  countryCode: string;
}) {
  const [mobile, setMobile] = useState("");
  return (
    <div className="jobs-inline">
      <p className="jobs-muted">{t("jobs.card.numberPending")}</p>
      <Field label={t("jobs.entry.mobile")}>
        <PhoneInput value={mobile} defaultCode={countryCode} onChange={setMobile} />
      </Field>
      <ActionButton
        variant="secondary"
        disabled={busy || !isValidPhone(mobile)}
        onAction={() => onSave(mobile)}
      >
        {t("jobs.sheet.addMobile")}
      </ActionButton>
    </div>
  );
}
