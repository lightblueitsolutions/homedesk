import { requireStaff } from "@/core/auth/access";
import { ImportScreen } from "@/modules/customers/components/ImportScreen";

export default async function CustomersImportPage() {
  await requireStaff("customers.view");
  await requireStaff("customers.import");
  return <ImportScreen />;
}
