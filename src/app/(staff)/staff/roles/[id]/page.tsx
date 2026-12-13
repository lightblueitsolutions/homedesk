import type { Metadata } from "next";
import { notFound, redirect } from "next/navigation";
import { PageHeader } from "@/core/ui";
import { t } from "@/core/i18n";
import { requireStaff } from "@/core/auth/access";
import { userClient } from "@/core/auth/supabase";
import { isUuid } from "@/core/auth/route";
import { groupPermissions } from "@/modules/access/admin-model";
import { loadPermissionKeys, loadRoleGrants, loadRoles } from "@/modules/access/server/admin-data";
import { copyRole, saveRole } from "@/modules/access/server/admin-actions";
import { CopyRoleButton, RoleEditor } from "@/modules/access/ui/admin/RoleEditor";
import { isEmailConfigured } from "@/core/auth/email";
import { RoleTwoFactor, type RoleTwoFactorValues } from "@/modules/access/ui/TwoFactorPanels";
import { saveRoleTwoFactor } from "@/modules/access/server/two-factor-actions";
import "@/modules/access/ui/admin/admin.css";
import { RoleAiAssistant } from "@/modules/ai-assistant/components/RoleAiAssistant";
import "@/modules/ai-assistant/components/ai-assistant.css";

export const metadata: Metadata = {
  title: `${t("access.admin.roles.editTitle")} · ${t("shell.product.name")}`,
};

/** Role editor (Owner only). Built-in roles are read-only; copy one to change it. */
export default async function RolePage({ params }: { params: Promise<{ id: string }> }) {
  const me = await requireStaff();
  if (!me.isOwner) redirect("/");
  const { id } = await params;
  if (!isUuid(id)) notFound();
  const db = await userClient();
  const [roles, keys, grants, ai, company] = await Promise.all([
    loadRoles(),
    loadPermissionKeys(),
    loadRoleGrants(id),
    db.from("roles").select("ai_assistant").eq("id", id).maybeSingle(),
    db
      .from("tenant_settings")
      .select("is_ai_connector_on")
      .eq("tenant_id", me.tenantId)
      .maybeSingle(),
  ]);
  const role = roles.find((r) => r.id === id);
  if (!role) notFound();
  const isOwnerRole = role.baseKey === "owner";
  const twoFactor = (await db.rpc("access_role_two_factor", { p_role_id: role.id }))
    .data as RoleTwoFactorValues | null;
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
      <RoleEditor
        role={role}
        groups={groupPermissions(keys)}
        grants={grants}
        readOnly={role.isBuiltIn}
        save={saveRole}
      />
      {/* Two-factor per role (standard 6.1 §5.7): every role, the Super Admin role too. */}
      {twoFactor ? (
        <section className="adm-panel">
          <h2 className="adm-panel__title">{t("access.twoFactor.title")}</h2>
          <p className="adm-muted">{t("access.twoFactor.roleHint")}</p>
          <RoleTwoFactor
            roleId={role.id}
            initial={twoFactor}
            emailReady={isEmailConfigured()}
            save={saveRoleTwoFactor}
          />
        </section>
      ) : null}
      <RoleAiAssistant
        roleId={role.id}
        on={(ai.data as { ai_assistant?: boolean } | null)?.ai_assistant === true}
        tenantOn={
          (company.data as { is_ai_connector_on?: boolean } | null)?.is_ai_connector_on === true
        }
      />
    </div>
  );
}
