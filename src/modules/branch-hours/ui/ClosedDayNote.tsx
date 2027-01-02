import { t } from "@/core/i18n";
import "./branch-hours.css";

/** The first entry note when the requested day is a closed day (warns, never blocks). */
export function ClosedDayNote({
  reason,
  isoDate,
}: {
  reason: { kind: "holiday"; name: string } | { kind: "weekday" } | null;
  isoDate: string;
}) {
  if (!reason) return null;
  const weekday = new Date(`${isoDate}T12:00:00Z`).getUTCDay();
  const day = t(`branchHours.weekdays.${weekday === 0 ? 7 : weekday}`);
  return (
    <p className="bh-closed-warning" role="status">
      {reason.kind === "holiday"
        ? t("branchHours.entryWarning.holiday", { name: reason.name })
        : t("branchHours.entryWarning.weekday", { day })}
    </p>
  );
}
