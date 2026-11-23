import Link from "next/link";
import type { Metadata } from "next";
import { redirect } from "next/navigation";
import { Badge, PageHeader } from "@/core/ui";
import { t } from "@/core/i18n";
import { requireStaff } from "@/core/auth/access";
import { loadRoles } from "@/modules/access/server/admin-data";
import { copyRole } from "@/modules/access/server/admin-actions";
import { CopyRoleButton } from "@/modules/access/ui/admin/RoleEditor";
import "@/modules/access/ui/admin/admin.css";

export const dynamic = "force-dynamic";

export const metadata: Metadata = {
  title: `${t("access.admin.roles.title")} · ${t("shell.product.name")}`,
};

/** Roles (Owner only): built-in roles to view and copy, and custom roles to edit. Section 4.6. */
export default async function RolesPage() {
  const me = await requireStaff();
  if (!me.isOwner) redirect("/");
  const roles = await loadRoles();
  return (
    <div className="app-stack">
      <PageHeader
        title={t("access.admin.roles.title")}
        breadcrumbs={[t("access.admin.nav.group"), t("access.admin.staff.title")]}
      />
      <p className="adm-muted">{t("access.admin.roles.hint")}</p>
      <ul className="adm-list" aria-label={t("access.admin.roles.title")}>
        {roles.map((r) => (
          <li key={r.id} className="adm-row adm-row--role">
            <div>
              <Link className="adm-row__title" href={`/staff/roles/${r.id}`}>
                {r.name}
              </Link>
              <div className="adm-row__sub">
                {r.isBuiltIn ? t("access.admin.roles.builtIn") : t("access.admin.roles.custom")}
                {r.isDriver ? ` · ${t("access.admin.roles.driver")}` : ""}
              </div>
            </div>
            <div>
              <span className="adm-label">{t("access.admin.roles.people")}</span>
              {t("access.admin.roles.peopleCount", { count: r.staffCount })}
            </div>
            <div>
              {r.isActive ? null : <Badge tone="neutral">{t("access.admin.roles.off")}</Badge>}
            </div>
            <div>
              {r.baseKey === "owner" ? null : (
                <CopyRoleButton sourceRoleId={r.id} sourceName={r.name} copy={copyRole} />
              )}
            </div>
          </li>
        ))}
      </ul>
    </div>
  );
}
