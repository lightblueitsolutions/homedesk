import type { Metadata } from "next";
import { notFound } from "next/navigation";
import { t } from "@/core/i18n";
import { requireStaff } from "@/core/auth/access";
import { userClient } from "@/core/auth/supabase";
import { isUuid } from "@/modules/recurring/model";
import { createPlan, editPlan } from "@/modules/recurring/server/actions";
import { loadForm, loadPlan } from "@/modules/recurring/server/data";
import { PlanForm } from "@/modules/recurring/ui/PlanForm";

export const metadata: Metadata = {
  title: `${t("recurring.form.editTitle")} · ${t("shell.product.name")}`,
};

/** Changes to a recurring order that has not ended; every change asks why and stays in its history. */
export default async function EditRecurringPage({ params }: { params: Promise<{ id: string }> }) {
  await requireStaff("jobs.manage_recurring");
  const { id } = await params;
  if (!isUuid(id)) notFound();
  const db = await userClient();
  const [form, page] = await Promise.all([loadForm(db, { plan_id: id }), loadPlan(db, id)]);
  if (!form?.plan || !form.customer) notFound();
  return (
    <PlanForm
      // Someone else's change in the meantime opens the form anew.
      key={form.plan.edits}
      form={form}
      signerName={page?.signed_by}
      create={createPlan}
      edit={editPlan}
    />
  );
}
