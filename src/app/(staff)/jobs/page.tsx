import type { Metadata } from "next";
import { t } from "@/core/i18n";
import { can, requireStaff } from "@/core/auth/access";
import { userClient } from "@/core/auth/supabase";
import { isUuid } from "@/modules/jobs/model";
import { loadBoard, loadContext } from "@/modules/jobs/server/data";
import { WorkspaceHome } from "@/modules/jobs/components/WorkspaceHome";
import {
  cancelWithCategory,
  confirmLead,
  createQuickEntry,
  listCancelCategories,
  refreshBoard,
  setDeliveredColumn,
  setLeadLocation,
} from "./actions";
import { pageBranch } from "@/core/branch/active";

export const metadata: Metadata = {
  title: `${t("jobs.nav.home")} · ${t("shell.product.name")}`,
};

/** The workspace home: pending leads first, then every open stage (Ibrahim's requirements 2-5). */
export default async function JobsHomePage({
  searchParams,
}: {
  searchParams: Promise<{ w?: string; b?: string }>;
}) {
  const me = await requireStaff("jobs.view_queue");
  const { w, b: fromAddress } = await searchParams;
  // The page's own ?b=, else the branch picked in the top bar (standard 6.1 section 9.2).
  const b = await pageBranch(fromAddress, me.branchIds);
  const db = await userClient();
  const ctx = await loadContext(db, me.tenantId, me.branchIds);
  const workspace = ctx.workspaces.find((x) => x.id === w) ?? ctx.workspaces[0];
  if (!workspace) return <p className="app-empty">{t("jobs.home.noWorkspaces")}</p>;
  const branchId = isUuid(b) && workspace.branchIds.includes(b) ? b : null;
  const [board, categories] = await Promise.all([
    loadBoard(db, workspace.id, branchId),
    listCancelCategories(),
  ]);
  if (!board) return <p className="app-empty">{t("jobs.errors.failed")}</p>;
  return (
    <WorkspaceHome
      key={`${workspace.id}:${branchId ?? "all"}`}
      workspaces={ctx.workspaces}
      branches={ctx.branches}
      buttons={ctx.buttons}
      workspaceId={workspace.id}
      branchId={branchId}
      initialBoard={board}
      timeZone={ctx.settings.timeZone}
      canCreate={can(me, "jobs.create_first_entry")}
      canConfirm={can(me, "jobs.move_stage")}
      canCancel={can(me, "jobs.cancel")}
      canSwitchDelivered={me.isOwner}
      countryCode={ctx.settings.countryCode}
      categories={categories}
      actions={{
        refresh: refreshBoard,
        confirm: confirmLead,
        quickEntry: createQuickEntry,
        cancel: cancelWithCategory,
        setLocation: setLeadLocation,
        setDeliveredColumn,
      }}
    />
  );
}
