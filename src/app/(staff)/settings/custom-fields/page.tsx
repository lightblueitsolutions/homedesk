import { requireSetting } from "@/modules/settings/server/frame";
import { CustomFieldsScreen } from "@/modules/settings/components/screens";

export default async function Page() {
  await requireSetting("access.manage_settings", "/settings/custom-fields");
  return <CustomFieldsScreen />;
}
