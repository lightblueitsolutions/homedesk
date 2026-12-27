import type { Metadata } from "next";
import { requireSetting } from "@/modules/settings/server/frame";
import { PageHeader } from "@/core/ui";
import { t } from "@/core/i18n";

import {
  loadBranches,
  loadRoleAreas,
  loadRoles,
  loadApproverChoices,
  loadTenantBasics,
} from "@/modules/access/server/admin-data";
import { saveModuleExclusions, saveStaff } from "@/modules/access/server/admin-actions";
import { StaffForm } from "@/modules/access/ui/admin/StaffForm";

export const metadata: Metadata = {
  title: `${t("access.admin.staff.addTitle")} · ${t("shell.product.name")}`,
};

/** Add a staff member (Owner, or a branch manager for their branches). */
export default async function NewStaffPage() {
  const me = await requireSetting("access.manage_staff", "/staff");
  const [roles, branches, approvers, basics, roleAreas] = await Promise.all([
    loadRoles(),
    loadBranches(),
    loadApproverChoices(null),
    loadTenantBasics(me.tenantId),
    loadRoleAreas(),
  ]);
  return (
    <div className="app-stack">
      <PageHeader
        title={t("access.admin.staff.addTitle")}
        breadcrumbs={[t("access.admin.nav.group"), t("access.admin.staff.title")]}
      />
      <p className="adm-muted">{t("access.admin.staff.addHint")}</p>
      <StaffForm
        initial={null}
        roles={roles}
        branches={branches.filter((b) => b.isActive).map((b) => ({ id: b.id, name: b.name }))}
        approvers={approvers}
        isOwner={me.isOwner}
        phoneCountryCode={basics.phoneCountryCode}
        save={saveStaff}
        roleAreas={roleAreas}
        isFrontDeskHub={basics.isFrontDeskHub}
        saveExclusions={saveModuleExclusions}
      />
    </div>
  );
}
