import { requireStaff } from "@/core/auth/access";
import { CustomFieldsScreen } from "@/modules/settings/components/screens";

export default async function Page() {
  await requireStaff("access.manage_settings");
  return <CustomFieldsScreen />;
}
