import { requireSetting } from "@/modules/settings/server/frame";
import { FlagTypesScreen } from "@/modules/customers/components/FlagTypesScreen";

export default async function CustomerFlagsPage() {
  await requireSetting("access.manage_settings", "/customers/flags");
  return <FlagTypesScreen />;
}
