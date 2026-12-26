import type { Metadata } from "next";
import { notFound } from "next/navigation";
import { t } from "@/core/i18n";
import { UnlinkedNotice } from "@/modules/leads/components/UnlinkedNotice";
import { requireStaff } from "@/core/auth/access";
import { userClient } from "@/core/auth/supabase";
import { BranchFormats } from "@/core/regional/BranchFormats";
import { getRegionalSettings } from "@/core/regional/server";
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

export const metadata: Metadata = {
  title: `${t("leads.call.title")} · ${t("shell.product.name")}`,
};

/** The lead call screen (Phase 2 section 4.1). Nothing shows for a lead the person may not see. */
export default async function LeadPage({
  params,
  searchParams,
}: {
  params: Promise<{ id: string }>;
  searchParams: Promise<{ unlinked?: string; job?: string }>;
}) {
  const me = await requireStaff();
  const { id } = await params;
  const { unlinked, job } = await searchParams;
  if (!isUuid(id)) notFound();
  const db = await userClient();
  const [lead, viewer, ctx] = await Promise.all([
    loadLead(db, id),
    leadsViewer(db, me),
    loadLeadsContext(db, me.branchIds),
  ]);
  if (!lead) notFound();
  const owners = lead.can_manage ? await loadOwnerOptions(db, lead.branch_id) : [];
  // The boxes for a time and the printed times both follow the lead's own branch (DL-5410).
  const regional = await getRegionalSettings(me.tenantId, lead.branch_id);
  return (
    <BranchFormats tenantId={me.tenantId} branchId={lead.branch_id}>
      <UnlinkedNotice reason={unlinked} jobId={job} />
      <LeadCallScreen
        lead={lead}
        timeZone={regional?.timeZone ?? viewer.timeZone}
        countryCode={viewer.countryCode}
        workspaces={ctx.workspaces}
        branches={ctx.branches}
        owners={owners}
        saveCall={recordCall}
        saveLead={updateLead}
      />
    </BranchFormats>
  );
}
