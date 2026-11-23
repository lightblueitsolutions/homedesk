"use client";

import { t } from "@/core/i18n";
import type { SmsErrorKey } from "../model";

/** The refusals of an SMS action, in words. */
export function SmsErrors({ errors }: { errors: SmsErrorKey[] }) {
  if (!errors.length) return null;
  return (
    <div className="sms-errors" role="alert">
      {errors.map((e) => (
        <p key={e}>{t(`sms.errors.${e}`)}</p>
      ))}
    </div>
  );
}
