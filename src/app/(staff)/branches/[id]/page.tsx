import type { Metadata } from "next";
import { notFound, redirect } from "next/navigation";
import { PageHeader } from "@/core/ui";
import { t } from "@/core/i18n";
import { can, requireStaff } from "@/core/auth/access";
import { isUuid } from "@/core/auth/route";
import {
  loadBranchDetail,
  loadBranches,
  loadRoles,
  loadStaffList,
  loadTenantBasics,
  loadWorkspaces,
  managesBranch,
} from "@/modules/access/server/admin-data";
import { saveBranch } from "@/modules/access/server/admin-actions";
import { BranchForm } from "@/modules/access/ui/admin/BranchForm";

export const dynamic = "force-dynamic";

export const metadata: Metadata = {
  title: `${t("access.admin.branches.detailTitle")} · ${t("shell.product.name")}`,
};

/** Branch detail: the Owner edits everything; a branch manager edits their branch's contact fields. */
export default async function BranchPage({ params }: { params: Promise<{ id: string }> }) {
  const me = await requireStaff();
  if (!me.isOwner && !can(me, "access.manage_staff")) redirect("/");
  const { id } = await params;
  if (!isUuid(id)) notFound();
  const [branch, branches, workspaces, staff, roles, basics] = await Promise.all([
    loadBranchDetail(id),
    loadBranches(),
    loadWorkspaces(),
    loadStaffList(me.tenantId),
    loadRoles(),
    loadTenantBasics(me.tenantId),
  ]);
  if (!branch) notFound();
  const manages = me.isOwner || (await managesBranch(id, me.staffId));
  const parentManager =
    !me.isOwner && branch.parentBranchId
      ? await managesBranch(branch.parentBranchId, me.staffId)
      : false;
  const bmRoles = new Set(roles.filter((r) => r.isBranchManager).map((r) => r.id));
  const live = staff.filter((s) => s.status !== "disabled");
  return (
    <div className="app-stack">
      <PageHeader
        title={branch.name}
        breadcrumbs={[t("access.admin.nav.group"), t("access.admin.branches.title")]}
      />
      {manages ? (
        <BranchForm
          initial={branch}
          isOwner={me.isOwner}
          mayChooseInCharge={me.isOwner || parentManager}
          defaultTradeName={basics.displayName}
          parents={branches.filter((b) => !b.parentBranchId && b.isActive)}
          workspaces={workspaces}
          managerCandidates={live
            .filter((s) => bmRoles.has(s.roleId))
            .map((s) => ({ id: s.id, name: s.fullName }))}
          staff={live.map((s) => ({ id: s.id, name: s.fullName }))}
          save={saveBranch}
        />
      ) : (
        <p className="adm-muted">{t("access.admin.branches.notYours")}</p>
      )}
    </div>
  );
}
