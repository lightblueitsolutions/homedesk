import type { Metadata } from "next";
import { t } from "@/core/i18n";
import { can, requireStaff } from "@/core/auth/access";
import { userClient } from "@/core/auth/supabase";
import {
  ComplaintsListScreen,
  type ListFilters,
} from "@/modules/complaints/ui/ComplaintsListScreen";
import { loadBranchOptions, loadComplaints } from "@/modules/complaints/server/data";
import { isUuid } from "@/modules/reports/model";
import { refreshComplaints } from "@/modules/complaints/server/actions";

export const metadata: Metadata = {
  title: `${t("complaints.list.title")} · ${t("shell.product.name")}`,
};

/**
 * Complaints (Phase 3 section 10). The database shows each person the complaints of the branches
 * where they manage complaints, and the ones given to them or made by them.
 * ?branch= opens the list for one of them.
 */
export default async function ComplaintsPage({
  searchParams,
}: {
  searchParams: Promise<{ branch?: string | string[] }>;
}) {
  const me = await requireStaff();
  const { branch } = await searchParams;
  const branchId = isUuid(branch) ? branch : "";
  const db = await userClient();
  const filters: ListFilters = { view: "open", mine: false, q: "", branchId };
  const [list, branches] = await Promise.all([
    loadComplaints(db, { view: "open", branchId }),
    loadBranchOptions(db, me.branchIds),
  ]);
  return (
    <ComplaintsListScreen
      initial={list ?? { server_time: new Date().toISOString(), items: [] }}
      filters={filters}
      canCreate={can(me, "jobs.manage_complaints")}
      branches={branches}
      refresh={refreshComplaints}
    />
  );
}
