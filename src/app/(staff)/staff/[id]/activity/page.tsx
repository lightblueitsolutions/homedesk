import Link from "next/link";
import type { Metadata } from "next";
import { notFound } from "next/navigation";
import { PageHeader } from "@/core/ui";
import { t } from "@/core/i18n";
import { can, requireStaff } from "@/core/auth/access";
import { getFormats } from "@/core/regional/server";
import { isUuid } from "@/core/auth/route";
import { parseActivityFilters } from "@/modules/access/activity-model";
import { loadActivityPage, loadBranches, loadStaffNames } from "@/modules/access/server/admin-data";
import { ActivityList, StaffTabs } from "@/modules/access/ui/admin/ActivityList";
import "@/modules/access/ui/admin/admin.css";

export const metadata: Metadata = {
  title: `${t("audit.staffTab.activity")} · ${t("shell.product.name")}`,
};

const PAGE = 50;

/**
 * A staff member's Activity tab (standard 10.3): everything they did and everything done to their
 * account. Same permission as the activity log; row level security decides which rows show.
 */
export default async function StaffActivityPage({
  params,
  searchParams,
}: {
  params: Promise<{ id: string }>;
  searchParams: Promise<Record<string, string | string[] | undefined>>;
}) {
  const me = await requireStaff("access.view_activity_log");
  const { id } = await params;
  if (!isUuid(id)) notFound();
  const sp = await searchParams;
  const paging = parseActivityFilters(sp);
  const [names, rows, branches] = await Promise.all([
    loadStaffNames(),
    loadActivityPage(
      {
        staffId: null,
        recordType: null,
        recordId: null,
        action: null,
        from: null,
        to: null,
        aboutStaffId: id,
        before: paging.before,
        beforeId: paging.beforeId,
      },
      PAGE,
    ),
    loadBranches(),
  ]);
  const person = names.find((n) => n.id === id);
  if (!person) notFound();
  const nameOf = new Map(names.map((n) => [n.id, n.name]));
  const branchOf = new Map(branches.map((b) => [b.id, b.name]));
  const last = rows.length === PAGE ? rows[rows.length - 1] : undefined;
  const nextHref = last
    ? `/staff/${id}/activity?${new URLSearchParams([
        ["before", last.created_at],
        ["beforeId", last.id],
      ])}`
    : null;
  const profileVisible = me.isOwner || can(me, "access.manage_staff");

  return (
    <div className="app-stack">
      <PageHeader
        title={t("audit.staffTab.title", { name: person.name })}
        breadcrumbs={[t("access.admin.nav.group"), t("access.admin.staff.title")]}
      />
      {profileVisible ? <StaffTabs staffId={id} current="activity" showActivity /> : null}
      <p className="adm-muted">{t("audit.staffTab.hint")}</p>
      <p>
        <Link className="adm-link" href={`/activity?about=${id}`}>
          {t("audit.staffTab.all")}
        </Link>
      </p>
      <ActivityList
        rows={rows}
        nameOf={nameOf}
        branchOf={branchOf}
        formats={await getFormats(me.tenantId)}
      />
      {nextHref ? (
        <Link className="adm-link-button adm-link-button--secondary" href={nextHref}>
          {t("access.admin.activity.older")}
        </Link>
      ) : null}
    </div>
  );
}
