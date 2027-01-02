import type { Metadata } from "next";
import { requireSetting } from "@/modules/settings/server/frame";
import { t } from "@/core/i18n";

import {
  loadBranches,
  loadRoles,
  loadStaffList,
  loadTwoFactorStates,
} from "@/modules/access/server/admin-data";
import { StaffList } from "@/modules/access/ui/admin/StaffList";

export const metadata: Metadata = {
  title: `${t("access.admin.staff.title")} · ${t("shell.product.name")}`,
};

/** Staff list: Owner (everyone) and branch managers (their branches). Section 4.1. */
export default async function StaffPage({
  searchParams,
}: {
  searchParams: Promise<{ status?: string; role?: string; two?: string }>;
}) {
  const me = await requireSetting("access.manage_staff", "/staff");
  const { status, role, two } = await searchParams;
  const [rows, branches, roles, twoFactor] = await Promise.all([
    loadStaffList(me.tenantId),
    loadBranches(),
    loadRoles(),
    loadTwoFactorStates(),
  ]);
  return (
    <StaffList
      rows={rows.map((r) => ({ ...r, twoFactor: twoFactor.get(r.id) ?? null }))}
      branches={branches.map((b) => ({ id: b.id, name: b.name }))}
      roles={roles.map((r) => ({ id: r.id, name: r.name }))}
      canAdd
      isOwner={me.isOwner}
      initialStatus={status === "locked" ? "locked" : ""}
      initialRoleId={role}
      initialTwoFactor={two === "missing" ? "missing" : ""}
    />
  );
}
