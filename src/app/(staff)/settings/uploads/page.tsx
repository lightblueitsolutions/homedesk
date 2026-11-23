import { requireStaff } from "@/core/auth/access";
import { UploadRulesScreen } from "@/modules/settings/components/UploadRulesScreen";

export default async function Page() {
  await requireStaff("access.manage_settings");
  return <UploadRulesScreen />;
}
