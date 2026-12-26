"use client";

import { t } from "@/core/i18n";
import { useFormats } from "@/core/regional/RegionalProvider";
import { historyText, type HistoryEntry } from "../extras";

const AUTO_CLOSE_REASONS = new Set([
  "invoice_missing",
  "balance_due",
  "payment_due",
  "fields_missing",
  "proof_needed",
  "upload_needed",
  "mobile_pending",
  "verification_required",
  "checklist_needed",
]);

/** Why the day-end auto-close left an order open (DL-2522): the rules' keys, in plain words. */
function autoCloseReasons(reason: string | null): string {
  const keys = (reason ?? "").split(",").filter(Boolean);
  const words = keys.map((k) =>
    t(`jobs.autoCloseReason.${AUTO_CLOSE_REASONS.has(k) ? k : "other"}`),
  );
  return [...new Set(words)].join(", ") || t("jobs.autoCloseReason.other");
}

type StageEntry = Extract<HistoryEntry, { kind: "stage" }>;

/** A move, a decision or a cancellation, as the order page has always said it. */
function stageText(h: StageEntry, stageName: (id: string | null) => string): string {
  const skipped = h.event === "auto_close_skipped";
  const because =
    h.reason && h.reason !== "category" && h.event !== "auto_closed" && !skipped
      ? ` · ${t(`jobs.cancelReason.${h.reason}`)}`
      : "";
  return (
    t(`jobs.event.${h.event}`, {
      from: stageName(h.from_stage_id),
      to: stageName(h.to_stage_id),
      reason: skipped ? autoCloseReasons(h.reason) : "",
    }) +
    because +
    (h.reason_text ? ` · ${h.reason_text}` : "")
  );
}

/**
 * Everything that happened to one order (Phase 1 sections 7.4 and 7.8, DL-5902): moves, edits with
 * the old and the new value, files, team, messages, notes and money, oldest first.
 */
export function JobHistory({
  entries,
  stageName,
  currency,
}: {
  entries: HistoryEntry[];
  stageName: (id: string | null) => string;
  currency: string;
}) {
  const formats = useFormats();
  return (
    <ol className="jobs-history">
      {entries.map((h, i) => (
        <li key={i}>
          <span className="jobs-history__when">{formats.dateTime(h.at)}</span>
          <span>
            {h.kind === "stage" ? stageText(h, stageName) : historyText(h, formats, currency)}
          </span>
          <span className="jobs-muted">
            {h.by ?? t(h.is_system ? "jobs.sheet.system" : "jobs.history.byOther")}
          </span>
        </li>
      ))}
    </ol>
  );
}
