"use client";

import { adminErrorText, type AdminErrorKey } from "../../admin-model";

/** The database's refusals, in plain words. */
export function Errors({ errors }: { errors: AdminErrorKey[] }) {
  if (!errors.length) return null;
  return (
    <div className="adm-errors" role="alert">
      {errors.map((e) => (
        <p key={e}>{adminErrorText(e)}</p>
      ))}
    </div>
  );
}
