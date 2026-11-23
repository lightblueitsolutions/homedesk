"use client";

import { useRouter } from "next/navigation";
import { useCallback, useState, type ReactNode } from "react";
import { t } from "@/core/i18n";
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

/** Runs one action: busy while it runs, errors when refused, the page refreshed when it worked. */
export function useAction(refresh = true) {
  const router = useRouter();
  const [busy, setBusy] = useState(false);
  const [errors, setErrors] = useState<MoneyErrorKey[]>([]);
  const run = useCallback(
    async <T,>(fn: () => Promise<MoneyResult<T>>): Promise<T | null> => {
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
  return (
    <section className="money-section">
      <div className="money-section__head">
        <h2 className="money-section__title">{title}</h2>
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
