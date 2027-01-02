"use client";
import { answered } from "@/core/idempotency/keyed";

import { useCallback, useId, useState, type ReactNode } from "react";
import { t } from "@/core/i18n";
import { Badge, Icon } from "@/core/ui";
import { useHeld } from "@/core/ui/held-fields";
import { useRefreshAndWait } from "@/core/ui/refresh-and-wait";
import type { MoneyErrorKey, MoneyResult } from "../model";

/** A fresh one-time key for one form: a double tap or a retry saves once (the database checks it). */
export const newKey = (): string => crypto.randomUUID();

/** The database's reasons for refusing a money action, in plain language. */
export function MoneyErrors({ errors }: { errors: MoneyErrorKey[] }) {
  if (!errors.length) return null;
  return (
    <div className="money-errors" role="alert">
      {errors.map((e) => (
        <p key={e}>{t(`money.errors.${e}`)}</p>
      ))}
    </div>
  );
}

/**
 * Runs one action: busy while it runs, errors when refused, the page refreshed when it worked.
 * The button stays busy until the new figures are on screen, so no old total shows as if the
 * save had failed (standard 8.1 section 25.4). Nothing is ever shown before the server agrees
 * (section 25.5: money is never optimistic).
 */
export function useAction(refresh = true, reRead?: () => void) {
  const [, refreshAndWait] = useRefreshAndWait();
  const [busy, setBusy] = useState(false);
  const [errors, setErrors] = useState<MoneyErrorKey[]>([]);
  const [held, heard] = useHeld(reRead);
  const run = useCallback(
    async <T,>(fn: () => Promise<MoneyResult<T>>): Promise<T | null> => {
      setBusy(true);
      setErrors([]);
      const r = await answered(fn);
      heard(r);
      if (!r.ok) {
        setBusy(false);
        setErrors(r.errors);
        return null;
      }
      if (refresh) await refreshAndWait();
      setBusy(false);
      return r.data;
    },
    [refreshAndWait, refresh, heard],
  );
  return { busy, errors, setErrors, run, held };
}

/** A section of a money screen. */
export function MoneySection({
  title,
  actions,
  children,
}: {
  title: string;
  actions?: ReactNode;
  children: ReactNode;
}) {
  const titleId = useId();
  return (
    <section className="money-section" aria-labelledby={titleId}>
      <div className="money-section__head">
        <h2 id={titleId} className="money-section__title">
          {title}
        </h2>
        {actions ? <div className="money-actions">{actions}</div> : null}
      </div>
      {children}
    </section>
  );
}

/** A label and a value in one row that wraps on a phone. */
export function MoneyLine({
  label,
  value,
  strong,
  tone,
}: {
  label: ReactNode;
  value: ReactNode;
  strong?: boolean;
  tone?: "danger" | "brand";
}) {
  return (
    <div
      className={`money-line${strong ? " money-line--strong" : ""}${tone ? ` money-line--${tone}` : ""}`}
    >
      <span className="money-line__label">{label}</span>
      <span className="money-line__value">{value}</span>
    </div>
  );
}

/** On a handover of somebody who had left: nobody confirmed it, and what was missing (DL-6049). */
export function WithoutCode({
  amount,
  expected,
  money,
}: {
  amount: number;
  expected?: number | null;
  money: (n: number) => string;
}) {
  const missing = Math.round(((expected ?? amount) - amount) * 100) / 100;
  return (
    <Badge tone="warn" glyph={<Icon name="alert" size={12} />}>
      {missing > 0
        ? t("money.statement.withoutCodeShort", { missing: money(missing) })
        : t("money.statement.withoutCode")}
    </Badge>
  );
}
