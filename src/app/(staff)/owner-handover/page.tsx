import type { Metadata } from "next";
import { PageHeader } from "@/core/ui";
import { t } from "@/core/i18n";
import { requireStaff } from "@/core/auth/access";
import { isUuid } from "@/core/auth/route";
import { userClient } from "@/core/auth/supabase";
import { loadRoles } from "@/modules/access/server/admin-data";
import { isOwnerLikeRole } from "@/modules/access/admin-model";
import { OwnerHandoverPanel, type OpenHandover } from "@/modules/access/ui/OwnerHandoverPanel";
import "@/modules/access/ui/admin/admin.css";

export const metadata: Metadata = {
  title: `${t("access.handover.title")} · ${t("shell.product.name")}`,
};

/**
 * Owner handover (standard 5.6, DL-2884). Any signed-in person may open it: an Owner starts or
 * follows their own handover, and the receiver confirms one waiting for them. Everyone else sees
 * that nothing is waiting. The database decides what each person may do.
 */
export default async function OwnerHandoverPage({
  searchParams,
}: {
  searchParams: Promise<{ to?: string }>;
}) {
  const me = await requireStaff();
  const { to } = await searchParams;
  const db = await userClient();
  const { data } = await db.rpc("owner_handover_mine");
  const h = data as Record<string, unknown> | null;
  const open: OpenHandover | null =
    h && typeof h.id === "string"
      ? {
          id: h.id,
          kind: h.kind === "transfer" ? "transfer" : "grant",
          status: h.status === "waiting_receiver" ? "waiting_receiver" : "confirming",
          isMine: Boolean(h.is_mine),
          fromName: String(h.from_name ?? ""),
          toName: String(h.to_name ?? ""),
          fromNewRole: typeof h.from_new_role === "string" ? h.from_new_role : null,
        }
      : null;

  let target: { id: string; name: string } | null = null;
  let roles: Array<{ id: string; name: string }> = [];
  if (!open && me.isOwner && isUuid(to) && to !== me.staffId) {
    const [person, all] = await Promise.all([
      db.from("staff_profiles").select("id, full_name").eq("id", to).maybeSingle(),
      loadRoles(db),
    ]);
    const p = person.data as { id: string; full_name: string } | null;
    if (p) target = { id: p.id, name: p.full_name };
    roles = all
      .filter((r) => r.isActive && !isOwnerLikeRole(r.id, all))
      .map((r) => ({ id: r.id, name: r.name }));
  }

  return (
    <div className="app-stack">
      <PageHeader
        title={t("access.handover.title")}
        breadcrumbs={[t("access.handover.breadcrumb")]}
      />
      <OwnerHandoverPanel open={open} target={target} roles={roles} />
    </div>
  );
}
