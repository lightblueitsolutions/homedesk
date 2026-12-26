import type { Metadata } from "next";
import { t } from "@/core/i18n";
import { requireStaff } from "@/core/auth/access";
import { userClient } from "@/core/auth/supabase";
import { isDay, isUuid } from "@/modules/insights/model";
import { loadDashboard } from "@/modules/insights/server/data";
import { DashboardScreen } from "@/modules/insights/components/DashboardScreen";
import "@/modules/insights/components/insights.css";
import { refreshDashboard } from "./actions";
import { pageBranch } from "@/core/branch/active";

export const metadata: Metadata = {
  title: `${t("insights.dashboard.title")} · ${t("shell.product.name")}`,
};

/** The dashboard (DL-350): ?d=YYYY-MM-DD for a day, ?b=<branch> for one location. */
export default async function DashboardPage({
  searchParams,
}: {
  searchParams: Promise<{ b?: string; d?: string }>;
}) {
  const me = await requireStaff();
  const { b: fromAddress, d } = await searchParams;
  // The page's own ?b=, else the branch picked in the top bar (standard 6.1 section 9.2).
  const b = await pageBranch(fromAddress, me.branchIds);
  const db = await userClient();
  const day = isDay(d) ? d : null;
  const branchId = isUuid(b) ? b : null;
  // A location the person may not see gives nothing back; fall back to their default view.
  const board =
    (await loadDashboard(db, day, branchId)) ??
    (branchId ? await loadDashboard(db, day, null) : null);
  if (!board) return <p className="app-empty">{t("insights.dashboard.nothing")}</p>;
  // A new day or location (from the pickers, links or the back button) starts a fresh screen.
  return (
    <DashboardScreen
      key={`${board.day}:${board.branch_id ?? "all"}:${fromAddress ? "address" : "picked"}`}
      initial={board}
      refresh={refreshDashboard}
    />
  );
}
