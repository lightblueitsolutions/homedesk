import type { Metadata } from "next";
import { notFound } from "next/navigation";
import { t } from "@/core/i18n";
import { requireStaff } from "@/core/auth/access";
import { userClient } from "@/core/auth/supabase";
import { BranchFormats } from "@/core/regional/BranchFormats";
import { leadsViewer } from "@/modules/leads/server/data";
import { isUuid } from "@/modules/recurring/model";
import {
  approvalLink,
  changeDate,
  finishApproval,
  finishItem,
  openMessage,
  prepareApproval,
  recordCall,
  removeApproval,
  setPlanState,
} from "@/modules/recurring/server/actions";
import { loadPlan } from "@/modules/recurring/server/data";
import { NextStepPanel } from "@/modules/next-steps/ui/NextStepPanel";
import { answerStep } from "@/modules/next-steps/server/actions";
import { loadNextSteps } from "@/modules/next-steps/server/data";
import { PlanScreen } from "@/modules/recurring/ui/PlanScreen";

export const metadata: Metadata = {
  title: `${t("recurring.plan.title")} · ${t("shell.product.name")}`,
};

/** One recurring order. The database decides whether this person may see it at all. */
export default async function RecurringPlanPage({ params }: { params: Promise<{ id: string }> }) {
  const me = await requireStaff();
  const { id } = await params;
  if (!isUuid(id)) notFound();
  const db = await userClient();
  const [page, viewer, nextSteps] = await Promise.all([
    loadPlan(db, id),
    leadsViewer(db, me),
    loadNextSteps(db, { planId: id }),
  ]);
  if (!page) notFound();
  return (
    <BranchFormats tenantId={me.tenantId} branchId={page.plan.branch_id}>
      <NextStepPanel
        about={{ planId: id }}
        data={nextSteps}
        actions={{ answer: answerStep, openMessage: null }}
      />
      <PlanScreen
        page={page}
        countryCode={viewer.countryCode}
        timeZone={viewer.timeZone}
        actions={{
          setState: setPlanState,
          changeDate,
          call: recordCall,
          finish: finishItem,
          openMessage,
          file: {
            prepare: prepareApproval,
            finish: finishApproval,
            remove: removeApproval,
            link: approvalLink,
          },
        }}
      />
    </BranchFormats>
  );
}
