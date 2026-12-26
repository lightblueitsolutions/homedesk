import { requireScreen } from "@/modules/settings/server/frame";
import { moduleOn } from "@/core/auth/company-plan";
import { FlagTypesScreen } from "@/modules/customers/components/FlagTypesScreen";

export default async function CustomerFlagsPage() {
  await requireScreen("customer_flags", "/customers/flags");
  // Recurring orders, win-back calls and next steps all leave such a customer alone.
  const [recurring, leads] = await Promise.all([moduleOn("recurring_orders"), moduleOn("leads")]);
  return <FlagTypesScreen contacts={recurring || leads} />;
}
