"use client";

import { t } from "@/core/i18n";
import type { LeadsErrorKey } from "../model";

/** The database's or the form's refusals, in plain words. */
export function LeadsErrors({ errors }: { errors: LeadsErrorKey[] }) {
  if (!errors.length) return null;
  return (
    <div className="leads-error" role="alert">
      {errors.map((e) => (
        <p key={e}>{t(`leads.errors.${e}`)}</p>
      ))}
    </div>
  );
}
