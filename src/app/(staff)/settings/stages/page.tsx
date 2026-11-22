import { requireStaff } from "@/core/auth/access";
import { StagesScreen } from "@/modules/settings/components/StagesScreen";

export default async function Page() {
  await requireStaff("access.manage_settings");
  return <StagesScreen />;
}
