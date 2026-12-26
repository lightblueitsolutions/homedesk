import { requireScreen } from "@/modules/settings/server/frame";
import { FlagTypesScreen } from "@/modules/customers/components/FlagTypesScreen";

export default async function CustomerFlagsPage() {
  await requireScreen("customer_flags", "/customers/flags");
  return <FlagTypesScreen />;
}
