import type { Metadata } from "next";
import { getRegionalSettings } from "@/core/regional/server";
import { redirect } from "next/navigation";
import { PageHeader } from "@/core/ui";
import { t } from "@/core/i18n";
import { getAccess, requireStaff } from "@/core/auth/access";
import {
  loadBranchCodeFormat,
  loadBranches,
  loadRoles,
  loadStaffList,
  loadTenantBasics,
  loadWorkspaces,
} from "@/modules/access/server/admin-data";
import { saveBranch } from "@/modules/access/server/admin-actions";
import { BranchForm } from "@/modules/access/ui/admin/BranchForm";
import { AddressSetupProvider } from "@/core/address/AddressForm";
import { getAddressSetup } from "@/core/address/server";

export const dynamic = "force-dynamic";

// The title carries the company's word for a branch, known once the person is (standard 3.2).
export async function generateMetadata(): Promise<Metadata> {
  await getAccess();
  return { title: `${t("access.admin.branches.addTitle")} · ${t("shell.product.name")}` };
}

/** Add a branch (Owner only). */
export default async function NewBranchPage() {
  const me = await requireStaff();
  if (!me.isOwner) redirect("/branches");
  const [branches, workspaces, staff, roles, basics, codeFormat] = await Promise.all([
    loadBranches(),
    loadWorkspaces(),
    loadStaffList(me.tenantId),
    loadRoles(),
    loadTenantBasics(me.tenantId),
    loadBranchCodeFormat(me.tenantId),
  ]);
  const addressSetup = await getAddressSetup(me.tenantId);
  const bmRoles = new Set(roles.filter((r) => r.isBranchManager).map((r) => r.id));
  const live = staff.filter((s) => s.status !== "disabled");
  return (
    <div className="app-stack">
      <PageHeader
        title={t("access.admin.branches.addTitle")}
        breadcrumbs={[t("access.admin.nav.group"), t("access.admin.branches.title")]}
      />
      <AddressSetupProvider {...addressSetup}>
        <BranchForm
          phoneCode={(await getRegionalSettings(me.tenantId, null))?.phoneCountryCode ?? ""}
          initial={null}
          isOwner
          mayChooseInCharge
          defaultTradeName={basics.displayName}
          parents={branches.filter((b) => !b.parentBranchId && b.isActive)}
          workspaces={workspaces}
          managerCandidates={live
            .filter((s) => bmRoles.has(s.roleId))
            .map((s) => ({ id: s.id, name: s.fullName }))}
          staff={live.map((s) => ({ id: s.id, name: s.fullName }))}
          codeFormat={codeFormat}
          save={saveBranch}
        />
      </AddressSetupProvider>
    </div>
  );
}
