import type { Metadata } from "next";
import { leaveSetting } from "@/modules/settings/server/frame";

import { PageHeader } from "@/core/ui";
import { t } from "@/core/i18n";
import { requireStaff } from "@/core/auth/access";
import { isUuid } from "@/core/auth/route";
import { loadRoleGrants, loadRoles } from "@/modules/access/server/admin-data";
import { saveRole } from "@/modules/access/server/admin-actions";
import { RoleEditor } from "@/modules/access/ui/admin/RoleEditor";
import "@/modules/access/ui/admin/admin.css";

export const metadata: Metadata = {
  title: `${t("access.admin.roles.newTitle")} · ${t("shell.product.name")}`,
};

/**
 * New Role (Owner only), empty or pre-filled from ?from=<role> (Duplicate, standard 6.3): all of
 * that role's access and "<name> (copy)". Nothing is saved until Proceed on step 2.
 */
export default async function NewRolePage({
  searchParams,
}: {
  searchParams: Promise<{ from?: string }>;
}) {
  const me = await requireStaff();
  if (!me.isOwner) await leaveSetting(me, "/staff/roles");
  const { from } = await searchParams;
  const roles = await loadRoles();
  const source =
    from && isUuid(from) ? roles.find((r) => r.id === from && !r.isOwnerLike) : undefined;
  const grants = source ? await loadRoleGrants(source.id) : {};
  return (
    <div className="app-stack">
      <PageHeader
        title={t("access.admin.roles.newTitle")}
        breadcrumbs={[t("access.admin.nav.group"), t("access.admin.roles.title")]}
      />
      <RoleEditor
        mode="new"
        role={{
          id: null,
          name: source ? t("access.admin.roles.copyName", { name: source.name }) : "",
          description: source?.description ?? "",
          isDriver: source?.isDriver ?? false,
          isActive: true,
          staffCount: 0,
          copiedFromRoleId: source?.id ?? null,
          savedAt: null,
        }}
        grants={grants}
        save={saveRole}
      />
    </div>
  );
}
