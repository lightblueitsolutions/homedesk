import type { Metadata } from "next";
import { t } from "@/core/i18n";
import { requireStaff } from "@/core/auth/access";
import { userClient } from "@/core/auth/supabase";
import { dashboardQuery, dashboardTries } from "@/modules/insights/model";
import { loadDashboard } from "@/modules/insights/server/data";
import { loadWords } from "@/modules/reports/server/data";
import { DashboardScreen } from "@/modules/insights/components/DashboardScreen";
import "@/modules/insights/components/insights.css";
import { refreshDashboard } from "./actions";
import { pageBranch } from "@/core/branch/active";

export const metadata: Metadata = {
  title: `${t("insights.dashboard.title")} · ${t("shell.product.name")}`,
};

/**
 * The dashboard (DL-350, DL-5832): ?d= for one day or ?from= and ?to= for more, ?b= for one location,
 * ?w= for one workspace.
 */
export default async function DashboardPage({
  searchParams,
}: {
  searchParams: Promise<Record<string, string | string[] | undefined>>;
}) {
  const me = await requireStaff();
  const address = await searchParams;
  const fromAddress = typeof address.b === "string" ? address.b : undefined;
  // The page's own ?b=, else the branch picked in the top bar (standard 6.1 section 9.2).
  const q = dashboardQuery({ ...address, b: await pageBranch(fromAddress, me.branchIds) });
  const db = await userClient();
  // A location the person may not see gives nothing back; the next try is their own view.
  const firstShown = async () => {
    for (const ask of dashboardTries(q)) {
      const shown = await loadDashboard(db, ask);
      if (shown) return shown;
    }
    return null;
  };
  const [board, words] = await Promise.all([firstShown(), loadWords(db, me.tenantId)]);
  if (!board) return <p className="app-empty">{t("insights.dashboard.nothing")}</p>;
  // New days or another location (from a link or the top bar) start a fresh screen. The back button
  // brings back the same page: the screen itself reads the address then.
  return (
    <DashboardScreen
      key={`${board.from}:${board.day}:${board.branch_id ?? "all"}:${board.workspace_id ?? "all"}:${fromAddress ? "address" : "picked"}`}
      initial={board}
      refresh={refreshDashboard}
      words={words}
    />
  );
}
