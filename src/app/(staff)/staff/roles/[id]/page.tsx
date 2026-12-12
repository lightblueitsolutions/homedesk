import type { Metadata } from "next";
import { notFound, redirect } from "next/navigation";
import { PageHeader } from "@/core/ui";
import { t } from "@/core/i18n";
import { requireStaff } from "@/core/auth/access";
import { isUuid } from "@/core/auth/route";
import { loadRoleGrants, loadRoles } from "@/modules/access/server/admin-data";
import { loadKeyAddedAt, loadRoleExtras } from "@/modules/access/server/role-data";
import { copyRole, saveRole } from "@/modules/access/server/admin-actions";
import { CopyRoleButton } from "@/modules/access/ui/admin/RoleEditor";
import { RoleForm } from "@/modules/access/ui/admin/RoleForm";

export const metadata: Metadata = {
  title: `${t("access.admin.roles.editTitle")} · ${t("shell.product.name")}`,
};

/**
 * A role in the role grid (Owner only, standard 6.3). Built-in roles are view-only; copy one to
 * change it. The Owner role always has everything, so its grid is view-only too.
 */
export default async function RolePage({ params }: { params: Promise<{ id: string }> }) {
  const me = await requireStaff();
  if (!me.isOwner) redirect("/");
  const { id } = await params;
  if (!isUuid(id)) notFound();
  const [roles, grants, extras, keyAddedAt] = await Promise.all([
    loadRoles(),
    loadRoleGrants(id),
    loadRoleExtras(),
    loadKeyAddedAt(),
  ]);
  const role = roles.find((r) => r.id === id);
  if (!role) notFound();
  const extra = extras.get(id);
  const isOwnerRole = role.baseKey === "owner";
  return (
    <div className="app-stack">
      <PageHeader
        title={role.name}
        breadcrumbs={[t("access.admin.nav.group"), t("access.admin.roles.title")]}
        actions={
          isOwnerRole ? undefined : (
            <CopyRoleButton sourceRoleId={role.id} sourceName={role.name} copy={copyRole} />
          )
        }
      />
      {isOwnerRole ? <p className="adm-note">{t("access.admin.roles.ownerNote")}</p> : null}
      <RoleForm
        key={extra?.savedAt ?? role.id}
        mode={role.isBuiltIn ? "view" : "edit"}
        role={{
          id: role.id,
          name: role.name,
          description: extra?.description ?? null,
          isDriver: role.isDriver,
          isActive: role.isActive,
          staffCount: role.staffCount,
        }}
        grants={grants}
        keyAddedAt={keyAddedAt}
        savedAt={extra?.savedAt ?? null}
        save={saveRole}
      />
    </div>
  );
}
