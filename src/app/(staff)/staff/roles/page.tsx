import Link from "next/link";
import { leaveSetting } from "@/modules/settings/server/frame";
import type { Metadata } from "next";

import { Badge, PageHeader } from "@/core/ui";
import { t } from "@/core/i18n";
import { requireStaff } from "@/core/auth/access";
import { loadRoles } from "@/modules/access/server/admin-data";
import "@/modules/access/ui/admin/admin.css";

export const metadata: Metadata = {
  title: `${t("access.admin.roles.title")} · ${t("shell.product.name")}`,
};

/**
 * Role Master (Owner only): every role with View or Edit, and Duplicate (standard 6.3), which opens
 * New Role pre-filled. The Owner role and its old copies are never duplicated.
 */
export default async function RolesPage() {
  const me = await requireStaff();
  if (!me.isOwner) await leaveSetting(me, "/staff/roles");
  const roles = await loadRoles();
  return (
    <div className="app-stack">
      <PageHeader
        title={t("access.admin.roles.title")}
        breadcrumbs={[t("access.admin.nav.group"), t("access.admin.staff.title")]}
        actions={
          <Link className="adm-link-button" href="/staff/roles/new">
            {t("access.admin.roles.newRole")}
          </Link>
        }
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
                {r.description ? ` · ${r.description}` : ""}
              </div>
            </div>
            <div>
              <span className="adm-label">{t("access.admin.roles.people")}</span>
              {t("access.admin.roles.peopleCount", { count: r.staffCount })}
            </div>
            <div>
              {r.isActive ? null : <Badge tone="neutral">{t("access.admin.roles.off")}</Badge>}
            </div>
            <div className="adm-buttons">
              <Link
                className="adm-link-button adm-link-button--secondary"
                href={`/staff/roles/${r.id}`}
              >
                {r.isBuiltIn ? t("access.admin.roles.view") : t("access.admin.roles.edit")}
              </Link>
              {r.isOwnerLike ? null : (
                <Link
                  className="adm-link-button adm-link-button--secondary"
                  href={`/staff/roles/new?from=${r.id}`}
                  aria-label={`${t("access.admin.roles.duplicate")}: ${r.name}`}
                >
                  {t("access.admin.roles.duplicate")}
                </Link>
              )}
            </div>
          </li>
        ))}
      </ul>
    </div>
  );
}
