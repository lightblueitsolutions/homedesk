import { requireScreen } from "@/modules/settings/server/frame";
import { CustomFieldsScreen } from "@/modules/settings/components/screens";

export default async function Page() {
  await requireScreen("custom_fields", "/settings/custom-fields");
  return <CustomFieldsScreen />;
}
