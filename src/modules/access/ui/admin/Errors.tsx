"use client";

import { t } from "@/core/i18n";
import type { AdminErrorKey } from "../../admin-model";

/** The database's refusals, in plain words. */
export function Errors({ errors }: { errors: AdminErrorKey[] }) {
  if (!errors.length) return null;
  return (
    <div className="adm-errors" role="alert">
      {errors.map((e) => (
        <p key={e}>{t(`access.admin.errors.${e}`)}</p>
      ))}
    </div>
  );
}
