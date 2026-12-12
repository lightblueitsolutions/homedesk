import Link from "next/link";
import { requireSetting } from "@/modules/settings/server/frame";
import type { Metadata } from "next";
import { Button, Input, PageHeader, Select } from "@/core/ui";
import { t } from "@/core/i18n";

import { isUuid } from "@/core/auth/route";
import { formatClockTime, formatShortDate } from "@/core/dates";
import {
  ACTION_PREFIX_RE,
  DATE_RE,
  changedFields,
  splitAction,
} from "@/modules/access/admin-model";
import {
  loadActivityPage,
  loadStaffNames,
  loadTenantBasics,
  type LogQuery,
} from "@/modules/access/server/admin-data";
import "@/modules/access/ui/admin/admin.css";

export const metadata: Metadata = {
  title: `${t("access.admin.activity.title")} · ${t("shell.product.name")}`,
};

const RECORD_TYPES = [
  "staff_profiles",
  "staff_branches",
  "roles",
  "role_permissions",
  "branches",
  "branch_managers",
  "branch_workspaces",
  "tenant_settings",
  "tenants",
  "workspaces",
  "customers",
  "jobs",
  "payments",
  "cash_handovers",
  "day_closes",
  "incentive_rules",
  "incentive_lines",
];

const PAGE = 50;

function label(prefix: string, key: string): string {
  const v = t(`${prefix}.${key}`);
  return v === `${prefix}.${key}` ? key.replace(/_/g, " ") : v;
}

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
 * Activity log (Phase 1 section 13): the Owner sees everything, a branch manager their branches'
 * entries (row level security decides). Filter by person, record, action and date. Read only:
 * the database refuses any change to these rows.
 */
export default async function ActivityPage({
  searchParams,
}: {
  searchParams: Promise<Record<string, string | undefined>>;
}) {
  const me = await requireSetting("access.view_activity_log", "/activity");
  const sp = await searchParams;
  const q: LogQuery = {
    staffId: isUuid(sp.who) ? sp.who : null,
    recordType: sp.type && /^[a-z_]{1,40}$/.test(sp.type) ? sp.type : null,
    recordId: isUuid(sp.record) ? sp.record : null,
    action: sp.action && ACTION_PREFIX_RE.test(sp.action) ? sp.action : null,
    from: sp.from && DATE_RE.test(sp.from) ? sp.from : null,
    to: sp.to && DATE_RE.test(sp.to) ? sp.to : null,
    before: sp.before && !Number.isNaN(Date.parse(sp.before)) ? sp.before : null,
    beforeId: isUuid(sp.beforeId) ? sp.beforeId : null,
  };
  const [rows, names, basics] = await Promise.all([
    loadActivityPage(q, PAGE),
    loadStaffNames(),
    loadTenantBasics(me.tenantId),
  ]);
  const nameOf = new Map(names.map((n) => [n.id, n.name]));
  const tz = basics.timeZone;
  const last = rows.length === PAGE ? rows[rows.length - 1] : undefined;
  const keep = new URLSearchParams(
    Object.entries({
      who: q.staffId,
      type: q.recordType,
      record: q.recordId,
      action: q.action,
      from: q.from,
      to: q.to,
    }).filter((e): e is [string, string] => Boolean(e[1])),
  );
  const nextHref = last
    ? `/activity?${new URLSearchParams([...keep, ["before", last.created_at], ["beforeId", last.id]])}`
    : null;

  return (
    <div className="app-stack">
      <PageHeader
        title={t("access.admin.activity.title")}
        breadcrumbs={[t("access.admin.nav.group")]}
      />
      <p className="adm-muted">{t("access.admin.activity.hint")}</p>
      {me.isOwner ? (
        // Standard 6.1 §8.8: the company export belongs to the Audit Trail, not its own menu item.
        <p>
          <Link href="/export" className="hd-focusable">
            {t("access.admin.activity.exportTab")}
          </Link>
        </p>
      ) : null}
      <form className="adm-filters" method="get" action="/activity" role="search">
        <label className="adm-muted" htmlFor="f-who">
          {t("access.admin.activity.who")}
          <Select
            id="f-who"
            name="who"
            defaultValue={q.staffId ?? ""}
            options={[
              { value: "", label: t("access.admin.activity.anyone") },
              ...names.map((n) => ({ value: n.id, label: n.name })),
            ]}
          />
        </label>
        <label className="adm-muted" htmlFor="f-type">
          {t("access.admin.activity.record")}
          <Select
            id="f-type"
            name="type"
            defaultValue={q.recordType ?? ""}
            options={[
              { value: "", label: t("access.admin.activity.anyRecord") },
              ...RECORD_TYPES.map((r) => ({
                value: r,
                label: label("access.admin.activity.records", r),
              })),
            ]}
          />
        </label>
        <label className="adm-muted" htmlFor="f-action">
          {t("access.admin.activity.action")}
          <Input
            id="f-action"
            name="action"
            defaultValue={q.action ?? ""}
            maxLength={80}
            placeholder="access.staff"
            spellCheck={false}
          />
        </label>
        <label className="adm-muted" htmlFor="f-from">
          {t("access.admin.activity.from")}
          <Input id="f-from" name="from" type="date" defaultValue={q.from ?? ""} />
        </label>
        <label className="adm-muted" htmlFor="f-to">
          {t("access.admin.activity.to")}
          <Input id="f-to" name="to" type="date" defaultValue={q.to ?? ""} />
        </label>
        {q.recordId ? <input type="hidden" name="record" value={q.recordId} /> : null}
        <div className="adm-buttons">
          <Button type="submit" variant="primary">
            {t("access.admin.activity.apply")}
          </Button>
          <Link className="adm-link-button adm-link-button--secondary" href="/activity">
            {t("access.admin.activity.clear")}
          </Link>
        </div>
      </form>
      {q.recordId ? <p className="adm-note">{t("access.admin.activity.oneRecord")}</p> : null}
      {rows.length === 0 ? (
        <p className="app-empty">{t("access.admin.activity.empty")}</p>
      ) : (
        <ul className="adm-log" aria-label={t("access.admin.activity.title")}>
          {rows.map((r) => {
            const a = splitAction(r.action);
            const href = recordHref(r.record_type, r.record_id);
            const who =
              r.actor_kind === "staff"
                ? (r.created_by && nameOf.get(r.created_by)) ||
                  t("access.admin.activity.staffMember")
                : t(`access.admin.activity.actors.${r.actor_kind}`);
            const changes = changedFields(r.old_values, r.new_values);
            const at = new Date(r.created_at);
            return (
              <li key={r.id} className="adm-log__row">
                <div className="adm-log__head">
                  <strong>
                    {label("access.admin.activity.records", r.record_type)} ·{" "}
                    {label("access.admin.activity.verbs", a.verb)}
                  </strong>
                  <span>{who}</span>
                  <span className="adm-muted">
                    {`${formatShortDate(at, tz)}, ${formatClockTime(at, tz)}`}
                  </span>
                  {r.ip_address ? (
                    <span className="adm-muted">
                      {t("access.admin.activity.address", { ip: r.ip_address })}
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
      )}
      {nextHref ? (
        <Link className="adm-link-button adm-link-button--secondary" href={nextHref}>
          {t("access.admin.activity.older")}
        </Link>
      ) : null}
    </div>
  );
}
