import type { Metadata } from "next";
import { notFound } from "next/navigation";
import { t } from "@/core/i18n";
import { requireStaff } from "@/core/auth/access";
import { userClient } from "@/core/auth/supabase";
import { searchCustomers } from "@/modules/complaints/server/actions";
import { stepFrom } from "@/modules/next-steps/model";
import { createPlanForStep } from "@/modules/next-steps/server/actions";
import { isUuid, startAgain } from "@/modules/recurring/model";
import { createPlan, editPlan } from "@/modules/recurring/server/actions";
import { loadForm, loadPlan } from "@/modules/recurring/server/data";
import { ChooseCustomerScreen, PlanForm } from "@/modules/recurring/ui/PlanForm";

export const metadata: Metadata = {
  title: `${t("recurring.form.newTitle")} · ${t("shell.product.name")}`,
};

/**
 * A new recurring order: from a customer, from a finished order ("Make this repeat"), from one that
 * has ended, or neither. Opened from a next step, saving it also answers that suggestion.
 */
export default async function NewRecurringPage({
  searchParams,
}: {
  searchParams: Promise<Partial<Record<"customer" | "job" | "plan" | "step", string | string[]>>>;
}) {
  await requireStaff("jobs.manage_recurring");
  const asked = await searchParams;
  const { customer, job, plan } = asked;
  const from = job ?? plan ?? customer;
  if (!from) return <ChooseCustomerScreen search={searchCustomers} />;
  if (!isUuid(from)) notFound();
  const db = await userClient();
  // What was agreed in the one that has ended is offered again.
  const ended = !job && plan ? ((await loadPlan(db, from))?.plan ?? null) : null;
  if (!job && plan && !ended?.ended_at) notFound();
  const form = await loadForm(
    db,
    job ? { job_id: from } : { customer_id: ended ? ended.customer_id : from },
  );
  if (!form?.customer) notFound();
  const filled = ended ? { ...form, start: { ...form.start, ...startAgain(ended) } } : form;
  const step = stepFrom(asked);
  return (
    <PlanForm
      key={from}
      form={filled}
      create={step ? createPlanForStep.bind(null, step) : createPlan}
      edit={editPlan}
    />
  );
}
