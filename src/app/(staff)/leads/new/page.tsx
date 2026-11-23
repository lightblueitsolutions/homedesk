import type { Metadata } from "next";
import { redirect } from "next/navigation";
import { t } from "@/core/i18n";
import { requireStaff } from "@/core/auth/access";
import { userClient } from "@/core/auth/supabase";
import { AddLeadForm } from "@/modules/leads/components/AddLeadForm";
import { leadsViewer, loadLeadsContext } from "@/modules/leads/server/data";
import "@/modules/leads/components/leads.css";
import { addLead, ownerOptions } from "../actions";

export const metadata: Metadata = {
  title: `${t("leads.add.title")} · ${t("shell.product.name")}`,
};

/** Add one lead: a walk-in enquiry, a referral or a campaign reply. */
export default async function NewLeadPage() {
  const me = await requireStaff();
  const db = await userClient();
  const viewer = await leadsViewer(db, me);
  if (!viewer.works && !viewer.manages) redirect("/");
  const ctx = await loadLeadsContext(db, me.branchIds);
  if (!ctx.branches.length) return <p className="app-empty">{t("leads.add.noBranch")}</p>;
  return (
    <AddLeadForm
      staffId={me.staffId}
      canAssign={viewer.manages}
      branches={ctx.branches}
      workspaces={ctx.workspaces}
      countryCode={viewer.countryCode}
      timeZone={viewer.timeZone}
      ownersFor={ownerOptions}
      submit={addLead}
    />
  );
}
