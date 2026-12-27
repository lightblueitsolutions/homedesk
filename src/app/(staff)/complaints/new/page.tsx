import type { Metadata } from "next";
import { t } from "@/core/i18n";
import { requireStaff } from "@/core/auth/access";
import { userClient } from "@/core/auth/supabase";
import { NewComplaintScreen } from "@/modules/complaints/ui/NewComplaintScreen";
import {
  loadBranchOptions,
  loadCustomer,
  loadJobContext,
  loadOptions,
  loadRatingJob,
} from "@/modules/complaints/server/data";
import {
  abandonComplaintPhoto,
  createComplaint,
  customerOrders,
  optionsForBranch,
  prepareComplaintPhoto,
  searchCustomers,
} from "@/modules/complaints/server/actions";
import { isUuid } from "@/modules/complaints/model";

export const metadata: Metadata = {
  title: `${t("complaints.new.title")} · ${t("shell.product.name")}`,
};

/**
 * A new complaint. It opens ready filled from a job (?job=), a customer (?customer=) or a low rating
 * (?rating=); with none it asks for the customer.
 */
export default async function NewComplaintPage({
  searchParams,
}: {
  searchParams: Promise<{ job?: string; customer?: string; rating?: string }>;
}) {
  const me = await requireStaff("jobs.manage_complaints");
  const q = await searchParams;
  const db = await userClient();
  let jobId = isUuid(q.job) ? q.job : null;
  const ratingId = isUuid(q.rating) ? q.rating : null;
  if (!jobId && ratingId) jobId = (await loadRatingJob(db, ratingId))?.job_id ?? null;
  const job = jobId ? await loadJobContext(db, jobId) : null;
  const customerId = job?.customer_id ?? (isUuid(q.customer) ? q.customer : null);
  const [customer, branches] = await Promise.all([
    customerId ? loadCustomer(db, customerId) : Promise.resolve(null),
    loadBranchOptions(db, me.branchIds),
  ]);
  const branchId = job?.branch_id ?? branches[0]?.id ?? "";
  const options = branchId ? await loadOptions(db, branchId) : null;
  return (
    <NewComplaintScreen
      context={{
        customer,
        job: job ? { id: job.id, job_number: job.job_number, branch_id: job.branch_id } : null,
        ratingId: job ? ratingId : null,
      }}
      branches={branches}
      initialBranchId={branchId}
      initialOptions={options}
      optionsFor={optionsForBranch}
      searchCustomers={searchCustomers}
      customerOrders={customerOrders}
      submit={createComplaint}
      photoActions={{ prepare: prepareComplaintPhoto, abandon: abandonComplaintPhoto }}
    />
  );
}
