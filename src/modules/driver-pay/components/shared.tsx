"use client";
import { answered } from "@/core/idempotency/keyed";

import { useCallback, useId, useState, type ReactNode } from "react";
import { Badge, Icon } from "@/core/ui";
import { t } from "@/core/i18n";
import { useHeld } from "@/core/ui/held-fields";
import { useRefreshAndWait } from "@/core/ui/refresh-and-wait";
import {
  needsConfirm,
  statusTone,
  type DriverPayErrorKey,
  type DriverPayResult,
  type PayoutLine,
  type PayoutStatus,
} from "../model";
import type { Formats } from "@/core/regional/bound";
import { useFormats } from "@/core/regional/RegionalProvider";

/** The database's reasons for refusing a driver pay action, in plain language. */
export function DriverPayErrors({ errors }: { errors: DriverPayErrorKey[] }) {
  if (!errors.length) return null;
  return (
    <div className="earn-errors" role="alert">
      {errors.map((e) => (
        <p key={e}>{t(`driverPay.errors.${e}`)}</p>
      ))}
    </div>
  );
}

/** Runs one action: busy while it runs, errors when refused, the page refreshed when it worked. */
export function useAction(refresh = true, reRead?: () => void) {
  const [, refreshAndWait] = useRefreshAndWait();
  const [busy, setBusy] = useState(false);
  const [errors, setErrors] = useState<DriverPayErrorKey[]>([]);
  const [held, heard] = useHeld(reRead);
  const run = useCallback(
    async <T,>(fn: () => Promise<DriverPayResult<T>>): Promise<T | null> => {
      setBusy(true);
      setErrors([]);
      const r = await answered(fn);
      heard(r);
      if (!r.ok) {
        setBusy(false);
        setErrors(r.errors);
        return null;
      }
      // Busy until the new figures are on screen (standard 8.1 section 25.4); never optimistic.
      if (refresh) await refreshAndWait();
      setBusy(false);
      return r.data;
    },
    [refreshAndWait, refresh, heard],
  );
  return { busy, errors, setErrors, run, held };
}

export function StatusBadge({ status }: { status: PayoutStatus }) {
  const glyph = status === "calculated" ? "clock" : status === "approved" ? "spark" : "check";
  return (
    <Badge tone={statusTone(status)} glyph={<Icon name={glyph} size={12} />}>
      {t(`driverPay.status.${status}`)}
    </Badge>
  );
}

/** How a line's amount was worked out, in one short row of facts. */
export function payoutFacts(l: PayoutLine, currency: string, formats: Formats): string[] {
  const facts: string[] = [];
  if (l.line_kind === "payout" && !l.is_entered) {
    facts.push(
      l.is_distance_known && l.distance_km !== null
        ? t("driverPay.line.distance", { km: Number(l.distance_km) })
        : t("driverPay.line.distanceUnknown"),
    );
    if (l.order_value !== null)
      facts.push(
        t("driverPay.line.orderValue", { amount: formats.money(l.order_value, currency) }),
      );
    if (Number(l.delivery_fee) > 0)
      facts.push(t("driverPay.line.fee", { amount: formats.money(l.delivery_fee, currency) }));
    facts.push(
      t("driverPay.line.calculated", { amount: formats.money(l.calculated_amount, currency) }),
    );
    if (Number(l.tip_amount) > 0)
      facts.push(t("driverPay.line.tip", { amount: formats.money(l.tip_amount, currency) }));
    if (l.is_full_time) facts.push(t("driverPay.line.fullTime"));
  }
  return facts;
}

/** One payout line as a card row. `lead` sits before the text (a row toggle on the payouts screen). */
export function PayoutRow({
  line,
  currency,
  showDriver = true,
  lead,
  actions,
}: {
  line: PayoutLine;
  currency: string;
  showDriver?: boolean;
  lead?: ReactNode;
  actions?: ReactNode;
}) {
  const formats = useFormats();
  const facts = payoutFacts(line, currency, formats);
  const title =
    line.line_kind === "correction"
      ? line.correction_kind === "tip"
        ? t("driverPay.kind.tipChange")
        : t("driverPay.kind.correction")
      : showDriver
        ? (line.driver_name ?? "")
        : (line.profile_name ?? "");
  return (
    <li className="earn-item">
      {lead ? <div className="earn-item__lead">{lead}</div> : null}
      <div className="earn-item__body">
        <div className="earn-item__main">
          <span className="earn-strong">{title}</span>
          <span
            className={`earn-amount${Number(line.payout_amount) < 0 ? " earn-amount--minus" : ""}`}
          >
            {formats.money(line.payout_amount, currency)}
          </span>
        </div>
        <div className="earn-item__meta">
          <StatusBadge status={line.status} />
          {line.is_external ? (
            <Badge tone="neutral" dot={false}>
              {t("driverPay.line.external")}
            </Badge>
          ) : null}
          {line.is_driver_changed ? (
            <Badge tone="warn" glyph={<Icon name="alert" size={12} />}>
              {t("driverPay.line.driverChanged")}
            </Badge>
          ) : null}
          <span className="earn-muted">
            {[
              line.line_kind === "correction" && showDriver ? line.driver_name : null,
              line.job_numbers.join(", "),
              formats.day(line.business_date),
              line.branch_name,
            ]
              .filter(Boolean)
              .join(" · ")}
          </span>
        </div>
        {facts.length ? <p className="earn-muted">{facts.join(" · ")}</p> : null}
        {needsConfirm(line) ? (
          <p className="earn-muted">{t("driverPay.line.driverChangedHint")}</p>
        ) : null}
        {line.is_entered ? (
          <p className="earn-muted">{t("driverPay.line.entered", { reason: line.reason ?? "" })}</p>
        ) : null}
        {line.override_amount !== null ? (
          <p className="earn-muted">
            {t("driverPay.line.override", {
              amount: formats.money(line.override_amount, currency),
              reason: line.override_reason ?? "",
            })}
          </p>
        ) : null}
        {line.line_kind === "correction" && line.reason && line.correction_kind !== "tip" ? (
          <p className="earn-muted">{line.reason}</p>
        ) : null}
        {line.status === "settled" && line.settled_by_name ? (
          <p className="earn-muted">
            {t("driverPay.line.settledBy", { name: line.settled_by_name })}
          </p>
        ) : null}
        {actions ? <div className="earn-actions">{actions}</div> : null}
      </div>
    </li>
  );
}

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
    <div className="earn-group">
      <span className="earn-label" id={id}>
        {label}
      </span>
      <div className="earn-seg" role="group" aria-labelledby={id}>
        {options.map((o) => (
          <button
            key={o.value}
            type="button"
            className="earn-seg__btn hd-focusable"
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
