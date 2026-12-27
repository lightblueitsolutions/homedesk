import type { Metadata } from "next";
import { redirect } from "next/navigation";
import { t } from "@/core/i18n";
import { can, requireStaff } from "@/core/auth/access";
import { userClient } from "@/core/auth/supabase";
import { leadsViewer, loadLeadsContext } from "@/modules/leads/server/data";
import { RecurringListScreen, type ListTab } from "@/modules/recurring/ui/RecurringListScreen";
import { LIST_VIEWS, isUuid } from "@/modules/recurring/model";
import { refreshCalls, refreshPlans } from "@/modules/recurring/server/actions";
import { loadCalls, loadPlans } from "@/modules/recurring/server/data";

export const metadata: Metadata = {
  title: `${t("recurring.list.title")} · ${t("shell.product.name")}`,
};

/**
 * Recurring orders (Phase 2 section 5), for whoever manages them or works the orders of a location.
 * ?tab= opens the calls to make or the customers who said no; ?status= and ?branch= narrow the list
 * (an alert and the morning briefing lead here with them).
 */
export default async function RecurringPage({
  searchParams,
}: {
  searchParams: Promise<Partial<Record<"tab" | "status" | "branch", string | string[]>>>;
}) {
  const me = await requireStaff();
  const manages = can(me, "jobs.manage_recurring");
  if (!manages && !can(me, "jobs.view_queue")) redirect("/");
  const { tab: asked, status, branch } = await searchParams;
  const tab: ListTab = asked === "calls" || asked === "declined" ? asked : "list";
  const view = LIST_VIEWS.find((v) => v === status) ?? "all";
  const branchId = isUuid(branch) ? branch : "";
  const db = await userClient();
  const [viewer, options, plans, calls] = await Promise.all([
    leadsViewer(db, me),
    loadLeadsContext(db, me.branchIds),
    tab === "calls"
      ? null
      : loadPlans(db, { view: tab === "declined" ? "declined" : view, branchId }),
    tab === "calls" ? loadCalls(db, { branchId }) : null,
  ]);
  return (
    <RecurringListScreen
      tab={tab}
      view={view}
      branchId={branchId}
      plans={plans}
      calls={calls}
      canManage={manages}
      branches={options.branches}
      workspaces={options.workspaces}
      countryCode={viewer.countryCode}
      actions={{ refresh: refreshPlans, refreshCalls }}
    />
  );
}
