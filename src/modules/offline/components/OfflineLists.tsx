"use client";

import { t } from "@/core/i18n";
import { reasonKey, type QueueItem, type SyncResult } from "../model";

const when = (iso: string, timeZone: string) =>
  new Date(iso).toLocaleTimeString("en-IN", { timeZone, hour: "numeric", minute: "2-digit" });

/** One line saying what a change is, in plain words (with the money, for a payment). */
export function changeLabel(
  c: { kind: QueueItem["kind"]; jobNumber: string; amount?: string; modeName?: string },
  currency: string,
): string {
  const job = t("field.job.title", { number: c.jobNumber });
  if (c.kind === "payment")
    return t("offline.kind.payment", {
      job,
      amount: `${currency} ${c.amount ?? ""}`.trim(),
      mode: c.modeName ?? "",
    });
  return t(`offline.kind.${c.kind}`, { job });
}

/** Changes waiting on this phone, in the order they will be sent. */
export function PendingList({
  items,
  currency,
  timeZone,
}: {
  items: QueueItem[];
  currency: string;
  timeZone: string;
}) {
  return (
    <ol className="offline-list">
      {items.map((q) => (
        <li key={q.id} className="offline-list__row">
          <span>
            {changeLabel(
              {
                kind: q.kind,
                jobNumber: q.jobNumber,
                amount: q.payment?.amount,
                modeName: q.payment?.modeName,
              },
              currency,
            )}
          </span>
          <span className="field-hint">
            {q.status === "stopped"
              ? t(reasonKey(q.stopKey))
              : t("offline.waiting.at", { time: when(q.at, timeZone) })}
          </span>
        </li>
      ))}
    </ol>
  );
}

/** What happened to sent changes: saved, a later change won (kept for the manager), or refused. */
export function OutcomeList({ results, currency }: { results: SyncResult[]; currency: string }) {
  return (
    <ul className="offline-list">
      {results.map((r) => (
        <li key={r.id} className={`offline-list__row offline-list__row--${r.outcome}`}>
          <span>{changeLabel(r, currency)}</span>
          <span className="offline-outcome">
            {t(`offline.outcome.${r.outcome}`)}
            {r.outcome === "refused" ? ` · ${t(reasonKey(r.key))}` : ""}
            {r.conflict ? ` · ${t("offline.outcome.keptForManager")}` : ""}
          </span>
          {r.outcome === "refused" && r.kind === "payment" ? (
            <span className="field-note field-note--warn">{t("offline.outcome.tellDesk")}</span>
          ) : null}
        </li>
      ))}
    </ul>
  );
}
