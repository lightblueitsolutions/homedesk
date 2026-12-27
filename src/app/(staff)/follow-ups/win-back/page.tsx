import type { Metadata } from "next";
import { redirect } from "next/navigation";
import { t } from "@/core/i18n";
import { requireStaff } from "@/core/auth/access";
import { userClient } from "@/core/auth/supabase";
import { PageHeader } from "@/core/ui";
import { WinBackScreen } from "@/modules/leads/components/WinBackScreen";
import { winBackFrom, winBackPastEnd, type Option } from "@/modules/leads/model";
import {
  leadsViewer,
  loadLeadsContext,
  loadOwnerOptions,
  loadWinBack,
  loadWinBackSettings,
} from "@/modules/leads/server/data";
import "@/modules/leads/components/leads.css";
import { assignWinBack } from "../../leads/actions";

export const metadata: Metadata = {
  title: `${t("leads.winBack.title")} · ${t("shell.product.name")}`,
};

/** The win-back list (Phase 2 section 5), for everyone who works the Follow-up list. */
export default async function WinBackPage({
  searchParams,
}: {
  searchParams: Promise<Record<string, string | string[] | undefined>>;
}) {
  const [me, query] = await Promise.all([requireStaff(), searchParams]);
  const filters = winBackFrom(query);
  const db = await userClient();
  const viewer = await leadsViewer(db, me);
  if (!viewer.works && !viewer.manages && !viewer.desk) redirect("/");
  const [list, settings, context] = await Promise.all([
    loadWinBack(db, filters),
    loadWinBackSettings(db, me.tenantId),
    loadLeadsContext(db, me.branchIds),
  ]);
  if (!settings)
    return (
      <div className="leads">
        <PageHeader title={t("leads.winBack.title")} />
        <p className="leads-error" role="alert">
          {t("leads.winBack.failed")}
        </p>
      </div>
    );
  const back = winBackPastEnd(filters, list);
  if (back) redirect(back);
  // Who may be named as the caller, for the locations on this page where the reader says so.
  const places = [...new Set(list.rows.filter((r) => r.can_assign).map((r) => r.branch_id))];
  const callers: Record<string, Option[]> = Object.fromEntries(
    await Promise.all(places.map(async (id) => [id, await loadOwnerOptions(db, id)] as const)),
  );
  return (
    <WinBackScreen
      list={list}
      filters={filters}
      settings={settings}
      countryCode={viewer.countryCode}
      branches={context.branches}
      workspaces={context.workspaces}
      callers={callers}
      canReport={me.isOwner || "insights.view_reports" in me.permissions}
      assign={assignWinBack}
    />
  );
}
