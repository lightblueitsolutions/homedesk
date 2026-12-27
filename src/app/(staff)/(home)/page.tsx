import type { Metadata } from "next";
import { t } from "@/core/i18n";
import Link from "next/link";
import { redirect } from "next/navigation";
import { can, requireStaff } from "@/core/auth/access";
import { moduleOn } from "@/core/auth/company-plan";
import { userClient } from "@/core/auth/supabase";
import { hasAnyTile, isUuid, type TodayBranch } from "@/modules/today/model";
import { loadToday } from "@/modules/today/server/data";
import { TodayBoard } from "@/modules/today/components/TodayBoard";
import "@/modules/customers/components/customers.css";
import "@/modules/jobs/components/jobs.css";
import "@/modules/today/components/today.css";
import { refreshHome, refreshToday } from "../today/actions";
import { loadHomePanels, startHomePanels } from "@/modules/today/server/home";
import {
  cancelWithCategory,
  confirmLead,
  listCancelCategories,
  setLeadLocation,
} from "../jobs/actions";
import { loadBriefingCard } from "@/modules/briefing/server/data";
import { loadSetup } from "@/modules/setup/server/data";
import { pageBranch } from "@/core/branch/active";

export const metadata: Metadata = {
  title: `${t("today.board.title")} · ${t("shell.product.name")}`,
};

/** The workspace home: the Today board (Phase 1 section 12). */
export default async function HomePage({
  searchParams,
}: {
  searchParams: Promise<{ b?: string; module?: string }>;
}) {
  const me = await requireStaff();
  // The page's own ?b=, else the branch picked in the top bar (standard 6.1 section 9.2).
  const { b: fromAddress, module } = await searchParams;
  const b = await pageBranch(fromAddress, me.branchIds);
  const branchId = isUuid(b) ? b : null;
  const db = await userClient();
  // Three reads that need nothing from the Today board start beside it (DL-5746).
  const started = startHomePanels(db, me, branchId);
  const briefingRead = loadBriefingCard(db);
  const categoriesRead = can(me, "jobs.cancel") ? listCancelCategories() : Promise.resolve([]);
  // Awaited below; a page that is left before that (setup, dashboard) must not report it.
  categoriesRead.catch(() => undefined);
  // The setup check and the Today board are read together (slow-clicks audit step 4, DL-2837):
  // both are read as the person, and the board is simply not shown when setup sends them away.
  const [setup, picked] = await Promise.all([
    me.isOwner ? loadSetup(db, me.tenantId) : Promise.resolve(null),
    loadToday(db, branchId),
  ]);
  // A new company's Owner lands in the setup wizard until it is finished (Phase 4 section 5).
  if (setup && !setup.finished) redirect("/setup");
  // A branch the person cannot see gives nothing back; fall back to all their branches.
  const board = picked ?? (branchId ? await loadToday(db, null) : null);
  if (!board) return <p className="app-empty">{t("today.board.failed")}</p>;
  // A view-only person (dashboard and nothing to do on the Today board) lands on the dashboard,
  // unless the plan is without it: that page would send them back here.
  if (!hasAnyTile(board) && can(me, "insights.view_dashboard") && (await moduleOn("insights")))
    redirect("/dashboard");
  const shown = board.branches.some((x) => x.id === branchId) ? branchId : null;
  // The approved prototype's home panels (DL-2140): each one reads what the person may already
  // see, and the lead buttons are the workspace home's own, with its own permission checks.
  const [panels, categories, open, briefing] = await Promise.all([
    loadHomePanels(db, me, shown, board, null, started),
    categoriesRead,
    // A board of one location names only that one: the choice still lists all of the person's own.
    shown && me.branchIds.length > 1
      ? db
          .from("branches")
          .select("id, name")
          .eq("is_active", true)
          .in("id", me.branchIds)
          .order("name")
      : Promise.resolve(null),
    // The morning briefing's short form; without one there is no card.
    briefingRead,
  ]);
  // The board switches location in place, so a pick in the top bar (which drops the location from
  // the address) must start it afresh even when it names the location the page opened on.
  const today = (
    <TodayBoard
      key={`${shown ?? "all"}:${fromAddress ? "address" : "picked"}`}
      initialBoard={board}
      branchId={shown}
      locations={(open?.data as TodayBranch[] | null | undefined) ?? undefined}
      refresh={refreshToday}
      home={{
        panels,
        briefing,
        refresh: refreshHome,
        lead: {
          canConfirm: can(me, "jobs.move_stage"),
          canCancel: can(me, "jobs.cancel"),
          categories,
          actions: {
            confirm: confirmLead,
            cancel: cancelWithCategory,
            setLocation: setLeadLocation,
          },
        },
      }}
    />
  );
  // The page of a part that is off in the plan sends the person here (src/proxy.ts).
  if (module !== "off") return today;
  return (
    <div className="app-stack">
      <p className="jobs-notice" role="status">
        {t("shell.company.moduleOff")}{" "}
        {me.isOwner ? (
          <Link href="/settings/subscription" className="hd-focusable">
            {t("shell.company.moduleOffPlan")}
          </Link>
        ) : (
          t("shell.company.moduleOffAsk")
        )}
      </p>
      {today}
    </div>
  );
}
