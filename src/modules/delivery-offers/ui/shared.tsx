"use client";
import { answered } from "@/core/idempotency/keyed";

import { useId, useState } from "react";
import { t } from "@/core/i18n";
import { useHeld } from "@/core/ui/held-fields";
import type { OffersErrorKey, OffersResult } from "../model";
import "./delivery-offers.css";

/** One of 2 to 4 choices (Build Brief 3.1): segmented buttons, never radio dots or tick-boxes. */
export function Segmented<T extends string>({
  value,
  options,
  onChange,
  label,
  disabled,
}: {
  value: T;
  options: Array<{ value: T; label: string }>;
  onChange: (v: T) => void;
  label: string;
  disabled?: boolean;
}) {
  const id = useId();
  return (
    <div className="dof-group">
      <span className="dof-label" id={id}>
        {label}
      </span>
      <div className="dof-seg" role="group" aria-labelledby={id}>
        {options.map((o) => (
          <button
            key={o.value}
            type="button"
            className="dof-seg__btn hd-focusable"
            aria-pressed={o.value === value}
            disabled={disabled}
            onClick={() => onChange(o.value)}
          >
            {o.label}
          </button>
        ))}
      </div>
    </div>
  );
}

export function OffersErrors({ errors }: { errors: OffersErrorKey[] }) {
  if (!errors.length) return null;
  return (
    <div className="dof-errors" role="alert">
      {errors.map((e) => (
        <p key={e}>{t(`deliveryOffers.errors.${e}`)}</p>
      ))}
    </div>
  );
}

/** Runs one action at a time and keeps its refusals for the screen. */
export function useOffersAction() {
  const [busy, setBusy] = useState(false);
  const [errors, setErrors] = useState<OffersErrorKey[]>([]);
  const [held, heard] = useHeld();
  const run = async (fn: () => Promise<OffersResult>): Promise<boolean> => {
    setBusy(true);
    setErrors([]);
    try {
      const r = await answered(fn);
      heard(r);
      if (!r.ok) setErrors(r.errors);
      return r.ok;
    } catch {
      setErrors(["failed"]);
      return false;
    } finally {
      setBusy(false);
    }
  };
  return { busy, errors, setErrors, run, held };
}

export const newKey = (): string => crypto.randomUUID();
