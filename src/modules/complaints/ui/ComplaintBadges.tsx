"use client";

import { Badge } from "@/core/ui";
import { t } from "@/core/i18n";
import {
  STATUS_TONE,
  escalationLevel,
  type ComplaintRow,
  type ComplaintStatus,
  type Priority,
} from "../model";

export function StatusBadge({ status }: { status: ComplaintStatus }) {
  return <Badge tone={STATUS_TONE[status]}>{t(`complaints.status.${status}`)}</Badge>;
}

export function PriorityBadge({ priority }: { priority: Priority }) {
  if (priority === "normal") return null;
  return (
    <Badge tone={priority === "high" ? "danger" : "neutral"} dot={false}>
      {t(`complaints.priority.${priority}`)}
    </Badge>
  );
}

/** "Passed to the branch manager" / "Passed to the Owner" when the complaint has escalated. */
export function EscalationBadge({
  complaint,
}: {
  complaint: Pick<ComplaintRow, "escalated_to_bm_at" | "escalated_to_ow_at">;
}) {
  const level = escalationLevel(complaint);
  if (!level) return null;
  return (
    <Badge tone="warn" dot={false}>
      {t(level === "owner" ? "complaints.escalated.owner" : "complaints.escalated.manager")}
    </Badge>
  );
}
