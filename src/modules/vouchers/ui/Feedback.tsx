"use client";

import { useId } from "react";
import { t } from "@/core/i18n";
import type { VoucherErrorKey } from "../model";
import "./vouchers.css";

export function VoucherErrors({ errors }: { errors: VoucherErrorKey[] }) {
  if (!errors.length) return null;
  return (
    <div role="alert" className="vch-errors">
      {errors.map((e) => (
        <p key={e}>{t(`vouchers.errors.${e}`)}</p>
      ))}
    </div>
  );
}

/** One of 2 to 4 choices (Build Brief 3.1): segmented buttons, never radio dots or tick-boxes. */
export function Segmented<T extends string>({
  value,
  options,
  labelOf,
  onChange,
  label,
  hint,
  disabled,
}: {
  value: T;
  options: readonly T[];
  labelOf: (o: T) => string;
  onChange: (v: T) => void;
  label: string;
  hint?: string;
  disabled?: boolean;
}) {
  const id = useId();
  return (
    <div className="vch-group">
      <span className="vch-label" id={id}>
        {label}
      </span>
      <div className="vch-seg" role="group" aria-labelledby={id}>
        {options.map((o) => (
          <button
            key={o}
            type="button"
            className="vch-seg__btn hd-focusable"
            aria-pressed={o === value}
            disabled={disabled}
            onClick={() => onChange(o)}
          >
            {labelOf(o)}
          </button>
        ))}
      </div>
      {hint ? <p className="vch-muted">{hint}</p> : null}
    </div>
  );
}

export const newKey = () => crypto.randomUUID();
