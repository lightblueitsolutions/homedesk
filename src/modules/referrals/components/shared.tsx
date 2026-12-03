"use client";

import { useRouter } from "next/navigation";
import { useCallback, useId, useState } from "react";
import { Badge } from "@/core/ui";
import { t } from "@/core/i18n";
import type { LineStatus, ReferralErrorKey, ReferralResult } from "../model";

/** The database's reasons for refusing a referral action, in plain language. */
export function ReferralErrors({ errors }: { errors: ReferralErrorKey[] }) {
  if (!errors.length) return null;
  return (
    <div className="ref-errors" role="alert">
      {errors.map((e) => (
        <p key={e}>{t(`referrals.errors.${e}`)}</p>
      ))}
    </div>
  );
}

/** Runs one action: busy while it runs, errors when refused, the page refreshed when it worked. */
export function useAction(refresh = true) {
  const router = useRouter();
  const [busy, setBusy] = useState(false);
  const [errors, setErrors] = useState<ReferralErrorKey[]>([]);
  const run = useCallback(
    async <T,>(fn: () => Promise<ReferralResult<T>>): Promise<T | null> => {
      setBusy(true);
      setErrors([]);
      const r = await fn().catch(() => ({ ok: false as const, errors: ["failed" as const] }));
      setBusy(false);
      if (!r.ok) {
        setErrors(r.errors);
        return null;
      }
      if (refresh) router.refresh();
      return r.data;
    },
    [router, refresh],
  );
  return { busy, errors, setErrors, run };
}

const TONE: Record<LineStatus, "warn" | "info" | "danger" | "brand"> = {
  pending_approval: "warn",
  approved: "info",
  rejected: "danger",
  settled: "brand",
};

export function LineStatusBadge({ status }: { status: LineStatus }) {
  return <Badge tone={TONE[status]}>{t(`referrals.status.${status}`)}</Badge>;
}

/** A row of buttons, one pressed (the segmented control of the design system's forms). */
export function Segmented<T extends string>({
  value,
  options,
  onChange,
  label,
  disabled,
}: {
  value: T;
  options: Array<{ value: T; label: string; disabled?: boolean }>;
  onChange: (v: T) => void;
  label: string;
  disabled?: boolean;
}) {
  const id = useId();
  return (
    <div className="ref-group">
      <span className="ref-label" id={id}>
        {label}
      </span>
      <div className="ref-seg" role="group" aria-labelledby={id}>
        {options.map((o) => (
          <button
            key={o.value}
            type="button"
            className="ref-seg__btn hd-focusable"
            aria-pressed={o.value === value}
            disabled={disabled || o.disabled}
            onClick={() => onChange(o.value)}
          >
            {o.label}
          </button>
        ))}
      </div>
    </div>
  );
}
