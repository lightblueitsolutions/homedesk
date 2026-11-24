"use client";

import { t } from "@/core/i18n";
import type { MembershipErrorKey } from "../model";
import "./memberships.css";

export function MembershipErrors({ errors }: { errors: MembershipErrorKey[] }) {
  if (!errors.length) return null;
  return (
    <div role="alert" className="mbr-errors">
      {errors.map((e) => (
        <p key={e}>{t(`memberships.errors.${e}`)}</p>
      ))}
    </div>
  );
}

export const newKey = () => crypto.randomUUID();
