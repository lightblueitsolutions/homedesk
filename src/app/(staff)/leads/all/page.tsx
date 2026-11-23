import type { Metadata } from "next";
import { t } from "@/core/i18n";
import { requireStaff } from "@/core/auth/access";
import { userClient } from "@/core/auth/supabase";
import { LeadsListScreen, type ListFilters } from "@/modules/leads/components/LeadsListScreen";
import {
  leadsViewer,
  loadLeads,
  loadLeadsContext,
  loadOwnerOptions,
} from "@/modules/leads/server/data";
import type { Option } from "@/modules/leads/model";
import "@/modules/leads/components/leads.css";
import { assignLeads, refreshLeads } from "../actions";

export const dynamic = "force-dynamic";

export const metadata: Metadata = {
  title: `${t("leads.all.title")} · ${t("shell.product.name")}`,
};

/** All leads (Phase 2 section 4.1, OW and BM): every lead of their branches, with filters. */
export default async function AllLeadsPage() {
  const me = await requireStaff("leads.import_assign");
  const db = await userClient();
  const viewer = await leadsViewer(db, me);
  const filters: ListFilters = {
    view: "all",
    status: "open",
    due: "any",
    q: "",
    branchId: "",
    ownerId: "",
    source: "",
  };
  const [list, ctx] = await Promise.all([
    loadLeads(db, { view: "all", status: "open" }),
    loadLeadsContext(db, me.branchIds),
  ]);
  // Everyone who may own leads in any of the person's branches, once each.
  const lists = await Promise.all(ctx.branches.map((b) => loadOwnerOptions(db, b.id)));
  const owners = [...new Map(lists.flat().map((o): [string, Option] => [o.id, o])).values()].sort(
    (a, b) => a.name.localeCompare(b.name),
  );
  return (
    <LeadsListScreen
      initial={list}
      filters={filters}
      timeZone={viewer.timeZone}
      canAdd
      canImport
      branches={ctx.branches}
      owners={owners}
      refresh={refreshLeads}
      assign={assignLeads}
    />
  );
}
