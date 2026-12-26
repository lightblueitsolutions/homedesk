import { requireScreen } from "@/modules/settings/server/frame";
import { moduleOn } from "@/core/auth/company-plan";
import { FlagTypesScreen } from "@/modules/customers/components/FlagTypesScreen";

export default async function CustomerFlagsPage() {
  await requireScreen("customer_flags", "/customers/flags");
  return <FlagTypesScreen recurring={await moduleOn("recurring_orders")} />;
}
