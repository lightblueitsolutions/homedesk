import Link from "next/link";
import { t } from "@/core/i18n";
import { formatClockTime, formatShortDate } from "@/core/dates";
import { changedFields, splitAction } from "../../admin-model";
import { labelOr, viaAiText } from "../../activity-model";
import type { LogRow } from "../../server/admin-data";

/** Where a log row's record opens, when HomeDesk has a screen for it. */
function recordHref(type: string, id: string | null): string | null {
  if (!id) return null;
  switch (type) {
    case "staff_profiles":
      return `/staff/${id}`;
    case "branches":
      return `/branches/${id}`;
    case "roles":
      return `/staff/roles/${id}`;
    case "customers":
      return `/customers/${id}`;
    case "jobs":
      return `/jobs/${id}`;
    default:
      return null;
  }
}

/**
 * The activity log rows (standard 10.2): what changed, who did it (their name at the time, or
 * today's name for rows from before names were kept), when, from which address and device.
 * Read only: the database refuses any change to these rows.
 */
export function ActivityList({
  rows,
  nameOf,
  branchOf,
  timeZone,
}: {
  rows: LogRow[];
  nameOf: Map<string, string>;
  branchOf: Map<string, string>;
  timeZone: string;
}) {
  if (rows.length === 0) return <p className="app-empty">{t("access.admin.activity.empty")}</p>;
  return (
    <ul className="adm-log" aria-label={t("access.admin.activity.title")}>
      {rows.map((r) => {
        const a = splitAction(r.action);
        const href = recordHref(r.record_type, r.record_id);
        const today = r.created_by ? nameOf.get(r.created_by) : undefined;
        const who =
          r.actor_kind === "staff"
            ? r.actor_display_name && today && today !== r.actor_display_name
              ? t("audit.row.formerName", { name: r.actor_display_name })
              : (r.actor_display_name ?? today ?? t("access.admin.activity.staffMember"))
            : (r.actor_display_name ?? t(`access.admin.activity.actors.${r.actor_kind}`));
        const changes = changedFields(r.old_values, r.new_values);
        const at = new Date(r.created_at);
        const branch = r.branch_id ? branchOf.get(r.branch_id) : undefined;
        return (
          <li key={r.id} className="adm-log__row">
            <div className="adm-log__head">
              <strong>
                {labelOr("access.admin.activity.records", r.record_type)} ·{" "}
                {labelOr("access.admin.activity.verbs", a.verb)}
              </strong>
              <span>{who}</span>
              <span className="adm-muted">
                {`${formatShortDate(at, timeZone)}, ${formatClockTime(at, timeZone)}`}
              </span>
              {branch ? <span className="adm-muted">{branch}</span> : null}
              {r.ip_address ? (
                <span className="adm-muted">
                  {t("access.admin.activity.address", { ip: r.ip_address })}
                </span>
              ) : null}
              {r.user_agent ? (
                <span className="adm-muted">{t("audit.row.device", { device: r.user_agent })}</span>
              ) : null}
              {r.via === "ai_connector" ? (
                <span className="adm-muted" data-testid="via-ai">
                  {t("audit.row.via", { how: viaAiText(r) })}
                </span>
              ) : null}
              {href ? (
                <a className="adm-link" href={href}>
                  {t("access.admin.activity.open")}
                </a>
              ) : null}
            </div>
            {changes.length ? (
              <ul className="adm-log__changes">
                {changes.slice(0, 12).map((c) => (
                  <li key={c.field}>
                    <code>{c.field}</code>
                    {`: ${c.from !== null ? `${c.from} → ${c.to}` : c.to}`}
                  </li>
                ))}
                {changes.length > 12 ? (
                  <li>{t("access.admin.activity.more", { count: changes.length - 12 })}</li>
                ) : null}
              </ul>
            ) : null}
          </li>
        );
      })}
    </ul>
  );
}

/** "Profile | Activity" on a staff member's pages (standard 10.3: User Master, Activity tab). */
export function StaffTabs({
  staffId,
  current,
  showActivity,
}: {
  staffId: string;
  current: "profile" | "activity";
  showActivity: boolean;
}) {
  if (!showActivity) return null;
  const tabs: Array<{ id: "profile" | "activity"; href: string }> = [
    { id: "profile", href: `/staff/${staffId}` },
    { id: "activity", href: `/staff/${staffId}/activity` },
  ];
  return (
    <nav className="adm-tabs" aria-label={t("audit.staffTab.activity")}>
      {tabs.map((tab) => (
        <Link
          key={tab.id}
          href={tab.href}
          className="adm-tabs__tab"
          aria-current={tab.id === current ? "page" : undefined}
        >
          {t(`audit.staffTab.${tab.id}`)}
        </Link>
      ))}
    </nav>
  );
}
