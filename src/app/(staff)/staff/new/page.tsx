import type { Metadata } from "next";
import { PageHeader } from "@/core/ui";
import { t } from "@/core/i18n";
import { requireStaff } from "@/core/auth/access";
import {
  loadBranches,
  loadRoles,
  loadStaffNames,
  loadTenantBasics,
} from "@/modules/access/server/admin-data";
import { saveStaff } from "@/modules/access/server/admin-actions";
import { StaffForm } from "@/modules/access/ui/admin/StaffForm";

export const dynamic = "force-dynamic";

export const metadata: Metadata = {
  title: `${t("access.admin.staff.addTitle")} · ${t("shell.product.name")}`,
};

/** Add a staff member (Owner, or a branch manager for their branches). */
export default async function NewStaffPage() {
  const me = await requireStaff("access.manage_staff");
  const [roles, branches, names, basics] = await Promise.all([
    loadRoles(),
    loadBranches(),
    loadStaffNames(),
    loadTenantBasics(me.tenantId),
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
        approvers={names}
        isOwner={me.isOwner}
        emailRequired={basics.signInMethod !== "password"}
        phoneCountryCode={basics.phoneCountryCode}
        save={saveStaff}
      />
    </div>
  );
}
