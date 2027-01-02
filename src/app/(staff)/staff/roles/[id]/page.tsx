import Link from "next/link";
import { leaveSetting } from "@/modules/settings/server/frame";
import type { Metadata } from "next";
import { notFound } from "next/navigation";
import { PageHeader } from "@/core/ui";
import { t } from "@/core/i18n";
import { requireStaff } from "@/core/auth/access";
import { userClient } from "@/core/auth/supabase";
import { isUuid } from "@/core/auth/route";
import { loadRoleGrants, loadRoles } from "@/modules/access/server/admin-data";
import { saveRole } from "@/modules/access/server/admin-actions";
import { RoleEditor } from "@/modules/access/ui/admin/RoleEditor";
import { isEmailConfigured } from "@/core/auth/email";
import { getFormats } from "@/core/regional/server";
import type { RoleTwoFactorValues } from "@/modules/access/ui/TwoFactorPanels";
import {
  giveFreshStep,
  saveRoleTwoFactor,
  startFreshStep,
} from "@/modules/access/server/two-factor-actions";
import "@/modules/access/ui/admin/admin.css";
import { RoleAiAssistant } from "@/modules/ai-assistant/components/RoleAiAssistant";
import "@/modules/ai-assistant/components/ai-assistant.css";
import { RoleTwoFactor } from "./parts";

export const metadata: Metadata = {
  title: `${t("access.admin.roles.editTitle")} · ${t("shell.product.name")}`,
};

/** One role (Owner only): custom roles are edited, built-in roles viewed (standard 6.3). */
export default async function RolePage({
  params,
  searchParams,
}: {
  params: Promise<{ id: string }>;
  searchParams: Promise<{ saved?: string }>;
}) {
  const me = await requireStaff();
  if (!me.isOwner) await leaveSetting(me, "/staff/roles");
  const { id } = await params;
  const { saved } = await searchParams;
  if (!isUuid(id)) notFound();
  const db = await userClient();
  const [roles, grants, ai, company] = await Promise.all([
    loadRoles(),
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
  const twoFactor = (
    await db.rpc("access_role_two_factor", {
      p_role_id: role.id,
      p_email_ready: isEmailConfigured(),
    })
  ).data as RoleTwoFactorValues | null;
  return (
    <div className="app-stack">
      <PageHeader
        title={role.name}
        breadcrumbs={[t("access.admin.nav.group"), t("access.admin.roles.title")]}
        actions={
          role.isOwnerLike ? undefined : (
            <Link
              className="adm-link-button adm-link-button--secondary"
              href={`/staff/roles/new?from=${role.id}`}
            >
              {t("access.admin.roles.duplicate")}
            </Link>
          )
        }
      />
      {role.baseKey === "owner" ? (
        <p className="adm-note">{t("access.admin.roles.ownerNote")}</p>
      ) : null}
      {saved ? (
        <p className="adm-note" role="status">
          {t("access.admin.saved")}
        </p>
      ) : null}
      <RoleEditor
        key={`${role.id}-${role.accessSavedAt ?? ""}`}
        mode={role.isBuiltIn ? "view" : "edit"}
        role={{
          id: role.id,
          name: role.name,
          description: role.description,
          isDriver: role.isDriver,
          isActive: role.isActive,
          staffCount: role.staffCount,
          copiedFromRoleId: null,
          savedAt: role.accessSavedAt,
        }}
        grants={grants}
        save={role.isBuiltIn ? undefined : saveRole}
      />
      {/* Two-factor per role (standard 6.1 §5.7): every role, the Super Admin role too. */}
      {twoFactor ? (
        <section className="adm-panel">
          <h2 className="adm-panel__title">{t("access.twoFactor.title")}</h2>
          <p className="adm-muted">{t("access.twoFactor.roleHint")}</p>
          <RoleTwoFactor
            roleId={role.id}
            initial={twoFactor}
            startsAt={
              twoFactor.starts_at
                ? (await getFormats(me.tenantId)).dateTime(twoFactor.starts_at)
                : undefined
            }
            emailReady={isEmailConfigured()}
            save={saveRoleTwoFactor}
            freshStep={{ start: startFreshStep, give: giveFreshStep }}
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
