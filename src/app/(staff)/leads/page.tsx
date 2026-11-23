import type { Metadata } from "next";
import { redirect } from "next/navigation";
import { t } from "@/core/i18n";
import { requireStaff } from "@/core/auth/access";
import { userClient } from "@/core/auth/supabase";
import { LeadsListScreen, type ListFilters } from "@/modules/leads/components/LeadsListScreen";
import { leadsViewer, loadLeads, loadLeadsContext } from "@/modules/leads/server/data";
import "@/modules/leads/components/leads.css";
import { refreshLeads } from "./actions";

export const dynamic = "force-dynamic";

export const metadata: Metadata = {
  title: `${t("leads.mine.title")} · ${t("shell.product.name")}`,
};

/** My leads (Phase 2 section 4.1): the person's own open leads, by next call date. */
export default async function MyLeadsPage() {
  const me = await requireStaff();
  const db = await userClient();
  const viewer = await leadsViewer(db, me);
  if (!viewer.works && !viewer.manages) redirect("/");
  const filters: ListFilters = {
    view: "mine",
    status: "open",
    due: "any",
    q: "",
    branchId: "",
    ownerId: "",
    source: "",
  };
  const [list, ctx] = await Promise.all([
    loadLeads(db, { view: "mine", status: "open" }),
    loadLeadsContext(db, me.branchIds),
  ]);
  return (
    <LeadsListScreen
      initial={list}
      filters={filters}
      timeZone={viewer.timeZone}
      canAdd={viewer.works || viewer.manages}
      canImport={viewer.manages}
      branches={ctx.branches}
      owners={[]}
      refresh={refreshLeads}
    />
  );
}
