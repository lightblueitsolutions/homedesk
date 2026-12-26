import type { Metadata } from "next";
import { notFound } from "next/navigation";
import { t } from "@/core/i18n";
import { requireStaff } from "@/core/auth/access";
import { userClient } from "@/core/auth/supabase";
import { searchCustomers } from "@/modules/complaints/server/actions";
import { isUuid } from "@/modules/recurring/model";
import { createPlan, editPlan } from "@/modules/recurring/server/actions";
import { loadForm } from "@/modules/recurring/server/data";
import { ChooseCustomerScreen, PlanForm } from "@/modules/recurring/ui/PlanForm";

export const metadata: Metadata = {
  title: `${t("recurring.form.newTitle")} · ${t("shell.product.name")}`,
};

/** A new recurring order: from a customer, from a finished order ("Make this repeat"), or neither. */
export default async function NewRecurringPage({
  searchParams,
}: {
  searchParams: Promise<{ customer?: string | string[]; job?: string | string[] }>;
}) {
  await requireStaff("jobs.manage_recurring");
  const { customer, job } = await searchParams;
  if (!customer && !job) return <ChooseCustomerScreen search={searchCustomers} />;
  if (!isUuid(job ?? customer)) notFound();
  const form = await loadForm(
    await userClient(),
    isUuid(job) ? { job_id: job } : { customer_id: customer as string },
  );
  if (!form?.customer) notFound();
  return (
    <PlanForm key={(job ?? customer) as string} form={form} create={createPlan} edit={editPlan} />
  );
}
