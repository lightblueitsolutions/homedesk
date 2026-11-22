"use client";

import { t } from "@/core/i18n";
import type { JobsErrorKey } from "../model";

/** The database's reasons for refusing an action, in plain language. */
export function ErrorList({ errors }: { errors: JobsErrorKey[] }) {
  if (!errors.length) return null;
  return (
    <div className="jobs-errors" role="alert">
      {errors.map((e) => (
        <p key={e}>{t(`jobs.errors.${e}`)}</p>
      ))}
    </div>
  );
}
