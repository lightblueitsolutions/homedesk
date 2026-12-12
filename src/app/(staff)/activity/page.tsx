import Link from "next/link";
import type { Metadata } from "next";
import { Button, Input, PageHeader, Select } from "@/core/ui";
import { t } from "@/core/i18n";
import { formatClockTime, formatShortDate } from "@/core/dates";
import { can, requireStaff } from "@/core/auth/access";
import {
  EXPORT_MAX_ROWS,
  LOG_MODULES,
  filterParams,
  labelOr,
  parseActivityFilters,
} from "@/modules/access/activity-model";
import {
  loadActivityChainStatus,
  loadActivityPage,
  loadBranches,
  loadStaffNames,
  loadTenantBasics,
} from "@/modules/access/server/admin-data";
import { ActivityList } from "@/modules/access/ui/admin/ActivityList";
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

/**
 * Activity log (Phase 1 section 13): the Owner sees everything, a branch manager their branches'
 * entries (row level security decides). Filter by person, record, action and date. Read only:
 * the database refuses any change to these rows.
 */
export default async function ActivityPage({
  searchParams,
}: {
  searchParams: Promise<Record<string, string | string[] | undefined>>;
}) {
  const me = await requireStaff("access.view_activity_log");
  const q = parseActivityFilters(await searchParams);
  const [rows, names, basics, branches, chain] = await Promise.all([
    loadActivityPage(q, PAGE),
    loadStaffNames(),
    loadTenantBasics(me.tenantId),
    loadBranches(),
    loadActivityChainStatus(),
  ]);
  const nameOf = new Map(names.map((n) => [n.id, n.name]));
  const branchOf = new Map(branches.map((b) => [b.id, b.name]));
  const last = rows.length === PAGE ? rows[rows.length - 1] : undefined;
  const keep = filterParams(q);
  const nextHref = last
    ? `/activity?${new URLSearchParams([...keep, ["before", last.created_at], ["beforeId", last.id]])}`
    : null;
  const mayDownload = me.isOwner || can(me, "access.export_activity_log");

  return (
    <div className="app-stack">
      <PageHeader
        title={t("access.admin.activity.title")}
        breadcrumbs={[t("access.admin.nav.group")]}
      />
      <p className="adm-muted">{t("access.admin.activity.hint")}</p>
      {/* Standard 6.1 §10.2: the result of the nightly tamper check, in plain words. */}
      <p className={chain && !chain.isOk ? "adm-errors" : "adm-muted"} role="status">
        {chain
          ? t(chain.isOk ? "access.admin.activity.chainOk" : "access.admin.activity.chainBad", {
              count: chain.checkedLinks,
              when: `${formatShortDate(new Date(chain.checkedAt), basics.timeZone)}, ${formatClockTime(new Date(chain.checkedAt), basics.timeZone)}`,
            })
          : t("access.admin.activity.chainNone")}
      </p>
      {mayDownload || me.isOwner ? (
        <div className="adm-buttons">
          {mayDownload ? (
            <>
              <a
                className="adm-link-button adm-link-button--secondary"
                href={`/activity/download?${keep}`}
                download
              >
                {t("audit.download.button")}
              </a>
              <span className="adm-muted">
                {t("audit.download.hint", { count: EXPORT_MAX_ROWS })}
              </span>
            </>
          ) : null}
          {me.isOwner ? (
            // Standard 6.1 §8.8: the company export belongs to the Audit Trail, not its own menu item.
            <Link href="/export" className="hd-focusable">
              {t("access.admin.activity.exportTab")}
            </Link>
          ) : null}
        </div>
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
        <label className="adm-muted" htmlFor="f-branch">
          {t("audit.filters.location")}
          <Select
            id="f-branch"
            name="branch"
            defaultValue={q.branchId ?? ""}
            options={[
              { value: "", label: t("audit.filters.anyLocation") },
              ...branches.map((b) => ({ value: b.id, label: b.name })),
            ]}
          />
        </label>
        <label className="adm-muted" htmlFor="f-module">
          {t("audit.filters.module")}
          <Select
            id="f-module"
            name="module"
            defaultValue={q.module ?? ""}
            options={[
              { value: "", label: t("audit.filters.anyModule") },
              ...LOG_MODULES.map((m) => ({ value: m, label: labelOr("audit.modules", m) })),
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
                label: labelOr("access.admin.activity.records", r),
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
        {q.aboutStaffId ? <input type="hidden" name="about" value={q.aboutStaffId} /> : null}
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
      <ActivityList rows={rows} nameOf={nameOf} branchOf={branchOf} timeZone={basics.timeZone} />
      {nextHref ? (
        <Link className="adm-link-button adm-link-button--secondary" href={nextHref}>
          {t("access.admin.activity.older")}
        </Link>
      ) : null}
    </div>
  );
}
