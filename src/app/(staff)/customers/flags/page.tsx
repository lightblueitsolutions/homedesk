import { requireStaff } from "@/core/auth/access";
import { FlagTypesScreen } from "@/modules/customers/components/FlagTypesScreen";

export default async function CustomerFlagsPage() {
  await requireStaff("access.manage_settings");
  return <FlagTypesScreen />;
}
