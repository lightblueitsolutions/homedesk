"use client";

import { useCallback, useState, type ReactNode } from "react";
import { Badge, Icon } from "@/core/ui";
import { t } from "@/core/i18n";
import { useRefreshAndWait } from "@/core/ui/refresh-and-wait";
import { statusTone, type EarningsErrorKey, type EarningsResult, type Line } from "../model";
import type { Formats } from "@/core/regional/bound";
import { useFormats } from "@/core/regional/RegionalProvider";

/** The database's reasons for refusing an earnings action, in plain language. */
export function EarningsErrors({ errors }: { errors: EarningsErrorKey[] }) {
  if (!errors.length) return null;
  return (
    <div className="earn-errors" role="alert">
      {errors.map((e) => (
        <p key={e}>{t(`earnings.errors.${e}`)}</p>
      ))}
    </div>
  );
}

/** Runs one action: busy while it runs, errors when refused, the page refreshed when it worked. */
export function useAction(refresh = true) {
  const [, refreshAndWait] = useRefreshAndWait();
  const [busy, setBusy] = useState(false);
  const [errors, setErrors] = useState<EarningsErrorKey[]>([]);
  const run = useCallback(
    async <T,>(fn: () => Promise<EarningsResult<T>>): Promise<T | null> => {
      setBusy(true);
      setErrors([]);
      const r = await fn().catch(() => ({ ok: false as const, errors: ["failed" as const] }));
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
    [refreshAndWait, refresh],
  );
  return { busy, errors, setErrors, run };
}

/** A line's status as a badge. */
export function StatusBadge({ status }: { status: Line["status"] }) {
  const glyph =
    status === "pending_approval"
      ? "clock"
      : status === "rejected"
        ? "x"
        : status === "settled"
          ? "check"
          : "spark";
  return (
    <Badge tone={statusTone(status)} glyph={<Icon name={glyph} size={12} />}>
      {t(`earnings.status.${status}`)}
    </Badge>
  );
}

/** How a line's amount was worked out, in one short row of facts. */
export function lineFacts(l: Line, currency: string, formats: Formats): string[] {
  const facts: string[] = [];
  if (l.share_percent !== null && l.share_percent !== undefined && Number(l.share_percent) < 100) {
    facts.push(t("earnings.line.share", { percent: Number(l.share_percent) }));
  }
  if (l.is_lead) facts.push(t("earnings.line.lead"));
  if (
    l.basis !== "flat_per_job" &&
    l.basis !== "plan_orders" &&
    l.sales !== null &&
    l.sales !== undefined
  ) {
    facts.push(t("earnings.line.sales", { amount: formats.money(l.sales, currency) }));
  }
  if (l.place) facts.push(t(`earnings.place.${l.place}`));
  if (l.tier) facts.push(t("earnings.line.tier", { n: l.tier }));
  if (l.first_amount !== null && l.first_amount !== undefined)
    facts.push(t("earnings.line.first", { amount: formats.money(l.first_amount, currency) }));
  if (l.note === "shares_not_set") facts.push(t("earnings.line.sharesNotSet"));
  return facts;
}

/** Why a correction line is there, and what became of its dispute. */
function LineStory({ line }: { line: Line }) {
  const d = line.dispute;
  return (
    <>
      {line.origin === "carried" ? (
        <p className="earn-muted">{t("earnings.line.carried")}</p>
      ) : null}
      {line.correct_reason ? (
        <p className="earn-muted">
          {t("earnings.line.correctReason", { reason: line.correct_reason })}
        </p>
      ) : line.made_reason && line.status !== "rejected" ? (
        <p className="earn-muted">{t("earnings.line.madeReason", { reason: line.made_reason })}</p>
      ) : null}
      {d?.status === "open" ? (
        <p>{t("earnings.dispute.open", { reason: d.reason })}</p>
      ) : d ? (
        <p className="earn-muted">
          {t(`earnings.dispute.${d.status}`, {
            name: d.decided_by ?? "",
            note: d.decision_note ?? "",
          })}
        </p>
      ) : null}
      {line.nobody_can_decide ? (
        <p className="earn-strong">{t("earnings.dispute.nobody")}</p>
      ) : null}
      {line.settle_by_other ? <p className="earn-muted">{t("earnings.line.byYou")}</p> : null}
    </>
  );
}

/** One incentive line as a card row. `lead` sits before the text (a row toggle on the lines screen). */
export function LineRow({
  line,
  currency,
  showPerson,
  lead,
  actions,
}: {
  line: Line;
  currency: string;
  showPerson: boolean;
  lead?: ReactNode;
  /** Buttons for this line, under its text. */
  actions?: ReactNode;
}) {
  const formats = useFormats();
  const facts = lineFacts(line, currency, formats);
  return (
    <li className="earn-item">
      {lead ? <div className="earn-item__lead">{lead}</div> : null}
      <div className="earn-item__body">
        <div className="earn-item__main">
          <span className="earn-strong">
            {showPerson && line.staff_name ? line.staff_name : line.rule_name}
          </span>
          <span
            className={`earn-amount${line.amount < 0 ? " earn-amount--minus" : ""}${
              line.status === "rejected" ? " earn-amount--struck" : ""
            }`}
          >
            {formats.money(line.amount, currency)}
          </span>
        </div>
        <div className="earn-item__meta">
          <StatusBadge status={line.status} />
          {line.line_kind === "correction" ? (
            <Badge tone="neutral" dot={false}>
              {t("earnings.kind.correction")}
            </Badge>
          ) : null}
          {line.dispute?.status === "open" ? (
            <Badge tone="warn" glyph={<Icon name="alert" size={12} />}>
              {t("earnings.lines.disputed")}
            </Badge>
          ) : null}
          <span className="earn-muted">
            {[
              t("earnings.lines.job", { number: line.job_number }),
              showPerson ? line.rule_name : null,
              formats.day(line.earned_on),
              line.branch_name,
            ]
              .filter(Boolean)
              .join(" · ")}
          </span>
        </div>
        {facts.length ? <p className="earn-muted">{facts.join(" · ")}</p> : null}
        {line.status === "rejected" && line.reject_reason ? (
          <p className="earn-muted">
            {line.is_system_rejection
              ? t("earnings.lines.systemRejected", { reason: line.reject_reason })
              : t("earnings.lines.rejectedBy", { reason: line.reject_reason })}
          </p>
        ) : null}
        {line.status === "settled" && line.settle_note ? (
          <p className="earn-muted">{line.settle_note}</p>
        ) : null}
        <LineStory line={line} />
        {actions ? <div className="earn-actions">{actions}</div> : null}
      </div>
    </li>
  );
}

/** The four status totals as a compact grid that wraps on a phone. */
export function TotalsGrid({
  totals,
  currency,
}: {
  totals: { pending_approval: number; approved: number; settled: number; rejected: number };
  currency: string;
}) {
  const formats = useFormats();
  const order = ["pending_approval", "approved", "settled", "rejected"] as const;
  return (
    <dl className="earn-totals">
      {order.map((s) => (
        <div key={s} className={`earn-total earn-total--${s}`}>
          <dt>{t(`earnings.status.${s}`)}</dt>
          <dd>{formats.money(totals[s], currency)}</dd>
        </div>
      ))}
    </dl>
  );
}
