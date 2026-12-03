"use client";

import { t } from "@/core/i18n";
import type { SmsOptionError } from "../model";

/** The refusals of an SMS option action, in plain words. */
export function SmsOptionErrors({ errors }: { errors: SmsOptionError[] }) {
  if (!errors.length) return null;
  return (
    <ul className="smsopt-errors" role="alert">
      {errors.map((e) => (
        <li key={e}>{t(`smsOptions.errors.${e}`)}</li>
      ))}
    </ul>
  );
}
