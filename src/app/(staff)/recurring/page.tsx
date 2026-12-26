import type { Metadata } from "next";
import { redirect } from "next/navigation";
import { t } from "@/core/i18n";
import { can, requireStaff } from "@/core/auth/access";
import { userClient } from "@/core/auth/supabase";
import { leadsViewer, loadLeadsContext } from "@/modules/leads/server/data";
import { RecurringListScreen, type ListTab } from "@/modules/recurring/ui/RecurringListScreen";
import { LIST_VIEWS, isUuid } from "@/modules/recurring/model";
import { DeclinedWhenAsked } from "@/modules/next-steps/ui/DeclinedWhenAsked";
import { refreshDeclined } from "@/modules/next-steps/server/actions";
import { loadDeclined } from "@/modules/next-steps/server/data";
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
  const { tab: opened, status, branch } = await searchParams;
  const tab: ListTab = opened === "calls" || opened === "declined" ? opened : "list";
  const view = LIST_VIEWS.find((v) => v === status) ?? "all";
  const branchId = isUuid(branch) ? branch : "";
  const db = await userClient();
  const [viewer, options, plans, calls, asked] = await Promise.all([
    leadsViewer(db, me),
    loadLeadsContext(db, me.branchIds),
    tab === "calls"
      ? null
      : loadPlans(db, { view: tab === "declined" ? "declined" : view, branchId }),
    tab === "calls" ? loadCalls(db, { branchId }) : null,
    tab === "declined" ? loadDeclined(db, { branchId }) : undefined,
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
      saidNoWhenAsked={<DeclinedWhenAsked initial={asked} refresh={refreshDeclined} />}
      actions={{ refresh: refreshPlans, refreshCalls }}
    />
  );
}
