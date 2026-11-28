"use client";

import { t } from "@/core/i18n";
import type { ComplaintErrorKey } from "../model";

/** The refusals of an action, in plain words from the language file. */
export function ComplaintsErrors({ errors }: { errors: ComplaintErrorKey[] }) {
  if (!errors.length) return null;
  return (
    <div className="cmp-error" role="alert">
      {errors.map((e) => (
        <p key={e}>{t(`complaints.errors.${e}`)}</p>
      ))}
    </div>
  );
}
