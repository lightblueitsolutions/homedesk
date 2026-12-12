import type { Metadata } from "next";
import { notFound, redirect } from "next/navigation";
import { PageHeader } from "@/core/ui";
import { t } from "@/core/i18n";
import { can, getAccess, requireStaff } from "@/core/auth/access";
import { isUuid } from "@/core/auth/route";
import {
  loadBranchCodeFormat,
  loadBranchDetail,
  loadBranches,
  loadRoles,
  loadStaffList,
  loadTenantBasics,
  loadWorkspaces,
  managesBranch,
} from "@/modules/access/server/admin-data";
import { saveBranch, saveBranchFormat } from "@/modules/access/server/admin-actions";
import { BranchFormatPanel } from "@/modules/access/ui/admin/BranchFormatPanel";
import { getRegionCatalogue, getRegionalSettings } from "@/core/regional/server";
import { BranchForm } from "@/modules/access/ui/admin/BranchForm";
import { AddressSetupProvider } from "@/core/address/AddressForm";
import { getAddressSetup } from "@/core/address/server";
import { userClient } from "@/core/auth/supabase";
import { companyDay, HOLIDAY_DAYS_AHEAD } from "@/modules/branch-hours/model";
import { loadBranchHours } from "@/modules/branch-hours/server/data";
import { addHoliday, removeHoliday, saveWeek } from "@/modules/branch-hours/server/actions";
import { BranchHoursPanel } from "@/modules/branch-hours/ui/BranchHoursPanel";
import { loadPincodes } from "@/modules/field-extras/server/data";
import { savePincodes } from "@/modules/field-extras/server/actions";
import { PincodePanel } from "@/modules/field-extras/ui/PincodePanel";
import { LogoPanel } from "@/modules/access/logos/LogoPanel";
import { removeLogo, uploadLogo } from "@/modules/access/logos/actions";
import { logoSrc } from "@/modules/access/logos/model";

// The title carries the company's word for a branch, known once the person is (standard 3.2).
export async function generateMetadata(): Promise<Metadata> {
  await getAccess();
  return { title: `${t("access.admin.branches.detailTitle")} · ${t("shell.product.name")}` };
}

/** Branch detail: the Owner edits everything; a branch manager edits their branch's contact fields. */
export default async function BranchPage({ params }: { params: Promise<{ id: string }> }) {
  const me = await requireStaff();
  const mayFormat = me.isOwner || can(me, "access.branch_formats");
  if (!me.isOwner && !can(me, "access.manage_staff") && !mayFormat) redirect("/");
  const { id } = await params;
  if (!isUuid(id)) notFound();
  const [branch, branches, workspaces, staff, roles, basics, codeFormat, region, company] =
    await Promise.all([
      loadBranchDetail(id),
      loadBranches(),
      loadWorkspaces(),
      loadStaffList(me.tenantId),
      loadRoles(),
      loadTenantBasics(me.tenantId),
      loadBranchCodeFormat(me.tenantId),
      getRegionCatalogue(),
      getRegionalSettings(me.tenantId),
    ]);
  if (!branch) notFound();
  const addressSetup = await getAddressSetup(me.tenantId, id);
  const manages = me.isOwner || (await managesBranch(id, me.staffId));
  const parentManager =
    !me.isOwner && branch.parentBranchId
      ? await managesBranch(branch.parentBranchId, me.staffId)
      : false;
  const today = companyDay(basics.timeZone);
  const hours = manages ? await loadBranchHours(await userClient(), id, today) : null;
  const pincodes = manages ? await loadPincodes(await userClient(), id) : null;
  const bmRoles = new Set(roles.filter((r) => r.isBranchManager).map((r) => r.id));
  const live = staff.filter((s) => s.status !== "disabled");
  return (
    <div className="app-stack">
      <PageHeader
        title={branch.name}
        breadcrumbs={[t("access.admin.nav.group"), t("access.admin.branches.title")]}
      />
      {manages ? (
        <AddressSetupProvider {...addressSetup}>
          <BranchForm
            phoneCode={(await getRegionalSettings(me.tenantId, id))?.phoneCountryCode ?? ""}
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
            codeFormat={codeFormat}
            save={saveBranch}
          />
        </AddressSetupProvider>
      ) : (
        <p className="adm-muted">{t("access.admin.branches.notYours")}</p>
      )}
      {/* Standard 6.1 §3.3: the location's own square logo, else the company's. */}
      {manages ? (
        <LogoPanel
          target="location"
          branchId={id}
          src={logoSrc(branch.logoPath)}
          fallbackSrc={logoSrc(basics.logoPath)}
          canEdit
          upload={uploadLogo}
          remove={removeLogo}
        />
      ) : null}
      {hours ? (
        <BranchHoursPanel
          branchId={id}
          initialWeek={hours.week}
          holidays={hours.holidays}
          today={today}
          lastHolidayDay={companyDay(basics.timeZone, HOLIDAY_DAYS_AHEAD)}
          saveWeek={saveWeek}
          addHoliday={addHoliday}
          removeHoliday={removeHoliday}
        />
      ) : null}
      {/* Standard 3.4: "This branch uses a different format". */}
      {company && (manages || mayFormat) ? (
        <BranchFormatPanel
          branchId={id}
          initial={branch.format}
          company={company}
          countries={region.countries}
          states={region.states}
          timeZones={Intl.supportedValuesOf("timeZone")}
          mayEdit={mayFormat}
          save={saveBranchFormat}
        />
      ) : null}
      {pincodes ? <PincodePanel branchId={id} initial={pincodes} save={savePincodes} /> : null}
    </div>
  );
}
