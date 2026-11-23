import type { Metadata } from "next";
import { notFound } from "next/navigation";
import { t } from "@/core/i18n";
import { requireStaff } from "@/core/auth/access";
import { userClient } from "@/core/auth/supabase";
import { LeadCallScreen } from "@/modules/leads/components/LeadCallScreen";
import { isUuid } from "@/modules/leads/model";
import {
  leadsViewer,
  loadLead,
  loadLeadsContext,
  loadOwnerOptions,
} from "@/modules/leads/server/data";
import "@/modules/leads/components/leads.css";
import { recordCall, updateLead } from "../actions";

export const dynamic = "force-dynamic";

export const metadata: Metadata = {
  title: `${t("leads.call.title")} · ${t("shell.product.name")}`,
};

/** The lead call screen (Phase 2 section 4.1). Nothing shows for a lead the person may not see. */
export default async function LeadPage({ params }: { params: Promise<{ id: string }> }) {
  const me = await requireStaff();
  const { id } = await params;
  if (!isUuid(id)) notFound();
  const db = await userClient();
  const [lead, viewer, ctx] = await Promise.all([
    loadLead(db, id),
    leadsViewer(db, me),
    loadLeadsContext(db, me.branchIds),
  ]);
  if (!lead) notFound();
  const owners = lead.can_manage ? await loadOwnerOptions(db, lead.branch_id) : [];
  return (
    <LeadCallScreen
      lead={lead}
      timeZone={viewer.timeZone}
      countryCode={viewer.countryCode}
      workspaces={ctx.workspaces}
      branches={ctx.branches}
      owners={owners}
      saveCall={recordCall}
      saveLead={updateLead}
    />
  );
}
