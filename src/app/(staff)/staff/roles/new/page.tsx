import type { Metadata } from "next";
import { redirect } from "next/navigation";
import { PageHeader } from "@/core/ui";
import { t } from "@/core/i18n";
import { requireStaff } from "@/core/auth/access";
import { loadKeyAddedAt } from "@/modules/access/server/role-data";
import { saveRole } from "@/modules/access/server/admin-actions";
import { RoleForm } from "@/modules/access/ui/admin/RoleForm";

export const metadata: Metadata = {
  title: `${t("roles.newTitle")} · ${t("shell.product.name")}`,
};

/** New role (Owner only, standard 6.3): 1. Details, 2. Access; Proceed on step 2 saves it. */
export default async function NewRolePage() {
  const me = await requireStaff();
  if (!me.isOwner) redirect("/");
  const keyAddedAt = await loadKeyAddedAt();
  return (
    <div className="app-stack">
      <PageHeader
        title={t("roles.newTitle")}
        breadcrumbs={[t("access.admin.nav.group"), t("access.admin.roles.title")]}
      />
      <RoleForm
        mode="new"
        role={{
          id: null,
          name: "",
          description: null,
          isDriver: false,
          isActive: true,
          staffCount: 0,
        }}
        grants={{}}
        keyAddedAt={keyAddedAt}
        savedAt={null}
        save={saveRole}
      />
    </div>
  );
}
