import type { Metadata } from "next";
import { t } from "@/core/i18n";
import { requireStaff } from "@/core/auth/access";
import { userClient } from "@/core/auth/supabase";
import { LeadImportScreen } from "@/modules/leads/components/LeadImportScreen";
import { leadsViewer, loadLeadsContext } from "@/modules/leads/server/data";
import "@/modules/leads/components/leads.css";
import { importLeads, ownerOptions } from "../actions";

export const metadata: Metadata = {
  title: `${t("leads.import.title")} · ${t("shell.product.name")}`,
};

/** Lead import (Phase 2 section 4.1, OW and BM): CSV or Excel, up to 5,000 rows. */
export default async function LeadImportPage() {
  const me = await requireStaff("leads.import_assign");
  const db = await userClient();
  const viewer = await leadsViewer(db, me);
  const ctx = await loadLeadsContext(db, me.branchIds);
  if (!ctx.branches.length) return <p className="app-empty">{t("leads.add.noBranch")}</p>;
  return (
    <LeadImportScreen
      staffId={me.staffId}
      branches={ctx.branches}
      workspaces={ctx.workspaces}
      countryCode={viewer.countryCode}
      ownersFor={ownerOptions}
      submit={importLeads}
    />
  );
}
