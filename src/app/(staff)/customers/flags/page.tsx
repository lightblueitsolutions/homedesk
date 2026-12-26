import { MayChange } from "@/core/ui/may-change";
import { maySetting } from "@/core/permissions/settings-access";
import { requireScreen } from "@/modules/settings/server/frame";
import { moduleOn } from "@/core/auth/company-plan";
import { FlagTypesScreen } from "@/modules/customers/components/FlagTypesScreen";

export default async function CustomerFlagsPage() {
  const me = await requireScreen("customer_flags", "/customers/flags");
  // Recurring orders, win-back calls and next steps all leave such a customer alone.
  const [recurring, leads] = await Promise.all([moduleOn("recurring_orders"), moduleOn("leads")]);
  return (
    <MayChange ok={maySetting(me, "customer_flags", "manage")}>
      <FlagTypesScreen contacts={recurring || leads} />
    </MayChange>
  );
}
