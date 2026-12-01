import type { Metadata } from "next";
import { t } from "@/core/i18n";
import { redirect } from "next/navigation";
import { can, requireStaff } from "@/core/auth/access";
import { userClient } from "@/core/auth/supabase";
import { hasAnyTile, isUuid } from "@/modules/today/model";
import { loadToday } from "@/modules/today/server/data";
import { TodayBoard } from "@/modules/today/components/TodayBoard";
import "@/modules/customers/components/customers.css";
import "@/modules/jobs/components/jobs.css";
import "@/modules/today/components/today.css";
import { refreshToday } from "./today/actions";
import { loadSetup } from "@/modules/setup/server/data";

export const metadata: Metadata = {
  title: `${t("today.board.title")} · ${t("shell.product.name")}`,
};

/** The workspace home: the Today board (Phase 1 section 12). */
export default async function HomePage({
  searchParams,
}: {
  searchParams: Promise<{ b?: string }>;
}) {
  const me = await requireStaff();
  const { b } = await searchParams;
  const branchId = isUuid(b) ? b : null;
  const db = await userClient();
  // A new company's Owner lands in the setup wizard until it is finished (Phase 4 section 5).
  if (me.isOwner && !(await loadSetup(db, me.tenantId)).finished) redirect("/setup");
  // A branch the person cannot see gives nothing back; fall back to all their branches.
  const board = (await loadToday(db, branchId)) ?? (branchId ? await loadToday(db, null) : null);
  if (!board) return <p className="app-empty">{t("today.board.failed")}</p>;
  // A view-only person (dashboard and nothing to do on the Today board) lands on the dashboard.
  if (!hasAnyTile(board) && can(me, "insights.view_dashboard")) redirect("/dashboard");
  const shown = board.branches.some((x) => x.id === branchId) ? branchId : null;
  return (
    <TodayBoard key={shown ?? "all"} initialBoard={board} branchId={shown} refresh={refreshToday} />
  );
}
