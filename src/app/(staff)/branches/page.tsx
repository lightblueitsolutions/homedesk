import Link from "next/link";
import type { Metadata } from "next";
import { redirect } from "next/navigation";
import { Badge, PageHeader } from "@/core/ui";
import { t } from "@/core/i18n";
import { can, getAccess, requireStaff } from "@/core/auth/access";
import { loadBranches } from "@/modules/access/server/admin-data";
import "@/modules/access/ui/admin/admin.css";

export const dynamic = "force-dynamic";

// The title carries the company's word for a branch, known once the person is (standard 3.2).
export async function generateMetadata(): Promise<Metadata> {
  await getAccess();
  return { title: `${t("access.admin.branches.title")} · ${t("shell.product.name")}` };
}

/** Branches: the Owner sees and edits all; a branch manager sees theirs (section 4.1, 4.5). */
export default async function BranchesPage() {
  const me = await requireStaff();
  if (!me.isOwner && !can(me, "access.manage_staff") && !can(me, "access.branch_formats"))
    redirect("/");
  const branches = await loadBranches();
  const nameOf = new Map(branches.map((b) => [b.id, b.name]));
  // Parents first, each followed by its child branches.
  const ordered = branches
    .filter((b) => !b.parentBranchId || !nameOf.has(b.parentBranchId))
    .flatMap((p) => [p, ...branches.filter((c) => c.parentBranchId === p.id)]);
  return (
    <div className="app-stack">
      <PageHeader
        title={t("access.admin.branches.title")}
        breadcrumbs={[t("access.admin.nav.group")]}
        actions={
          me.isOwner ? (
            <Link className="adm-link-button" href="/branches/new">
              {t("access.admin.branches.add")}
            </Link>
          ) : undefined
        }
      />
      {ordered.length === 0 ? (
        <p className="app-empty">{t("access.admin.branches.empty")}</p>
      ) : (
        <ul className="adm-list" aria-label={t("access.admin.branches.title")}>
          {ordered.map((b) => (
            <li key={b.id} className="adm-row adm-row--branch">
              <div>
                <Link className="adm-row__title" href={`/branches/${b.id}`}>
                  {b.name}
                </Link>
                {b.parentBranchId ? (
                  <div className="adm-row__sub">
                    {t("access.admin.branches.childOf", {
                      name: nameOf.get(b.parentBranchId) ?? "-",
                    })}
                  </div>
                ) : null}
              </div>
              <div>
                <span className="adm-label">{t("access.admin.branches.typeLabel")}</span>
                {b.typeLabel}
              </div>
              <div>
                <span className="adm-label">{t("access.admin.branches.code")}</span>
                {b.branchCode}
              </div>
              <div>
                <Badge tone={b.isActive ? "brand" : "neutral"}>
                  {b.isActive ? t("access.admin.branches.on") : t("access.admin.branches.off")}
                </Badge>
              </div>
            </li>
          ))}
        </ul>
      )}
    </div>
  );
}
