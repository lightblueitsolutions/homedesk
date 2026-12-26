"use client";

import { t } from "@/core/i18n";
import { reasonKey, type QueueItem, type SyncResult } from "../model";
import { useFormats } from "@/core/regional/RegionalProvider";
import type { Formats } from "@/core/regional/bound";

/** One line saying what a change is, in plain words (with the money, for a payment). */
export function changeLabel(
  c: { kind: QueueItem["kind"]; jobNumber: string; amount?: string; modeName?: string },
  formats: Formats,
): string {
  const job = t("field.job.title", { number: c.jobNumber });
  if (c.kind === "payment")
    return t("offline.kind.payment", {
      job,
      amount: c.amount ? formats.money(c.amount) : "",
      mode: c.modeName ?? "",
    });
  return t(`offline.kind.${c.kind}`, { job });
}

/** Changes waiting on this phone, in the order they will be sent. */
export function PendingList({ items }: { items: QueueItem[] }) {
  const formats = useFormats();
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
              formats,
            )}
          </span>
          <span className="field-hint">
            {q.status === "stopped"
              ? t(reasonKey(q.stopKey))
              : t("offline.waiting.at", { time: formats.time(q.at) })}
          </span>
        </li>
      ))}
    </ol>
  );
}

/** What happened to sent changes: saved, a later change won (kept for the manager), or refused. */
export function OutcomeList({ results }: { results: SyncResult[] }) {
  const formats = useFormats();
  return (
    <ul className="offline-list">
      {results.map((r) => (
        <li key={r.id} className={`offline-list__row offline-list__row--${r.outcome}`}>
          <span>{changeLabel(r, formats)}</span>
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
