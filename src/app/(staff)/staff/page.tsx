import type { Metadata } from "next";
import { t } from "@/core/i18n";
import { requireStaff } from "@/core/auth/access";
import { loadBranches, loadRoles, loadStaffList } from "@/modules/access/server/admin-data";
import { StaffList } from "@/modules/access/ui/admin/StaffList";

export const dynamic = "force-dynamic";

export const metadata: Metadata = {
  title: `${t("access.admin.staff.title")} · ${t("shell.product.name")}`,
};

/** Staff list: Owner (everyone) and branch managers (their branches). Section 4.1. */
export default async function StaffPage({
  searchParams,
}: {
  searchParams: Promise<{ status?: string }>;
}) {
  const me = await requireStaff("access.manage_staff");
  const { status } = await searchParams;
  const [rows, branches, roles] = await Promise.all([
    loadStaffList(me.tenantId),
    loadBranches(),
    loadRoles(),
  ]);
  return (
    <StaffList
      rows={rows}
      branches={branches.map((b) => ({ id: b.id, name: b.name }))}
      roles={roles.map((r) => ({ id: r.id, name: r.name }))}
      canAdd
      isOwner={me.isOwner}
      initialStatus={status === "locked" ? "locked" : ""}
    />
  );
}
