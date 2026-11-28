"use client";

import { t } from "@/core/i18n";
import type { PointsErrorKey } from "../model";

export function PointsErrors({ errors }: { errors: PointsErrorKey[] }) {
  if (!errors.length) return null;
  return (
    <div role="alert" className="pts-errors">
      {errors.map((e) => (
        <p key={e}>{t(`loyalty.errors.${e}`)}</p>
      ))}
    </div>
  );
}

export const newKey = () => crypto.randomUUID();
