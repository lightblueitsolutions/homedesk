import { requireStaff } from "@/core/auth/access";
import { CustomerDirectory } from "@/modules/customers/components/CustomerDirectory";

export default async function CustomersPage() {
  // Checked here too, not only in the customers frame (review S1, DL-2830).
  await requireStaff("customers.view");
  return <CustomerDirectory />;
}
