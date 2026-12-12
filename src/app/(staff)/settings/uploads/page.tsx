import { requireSetting } from "@/modules/settings/server/frame";
import { UploadRulesScreen } from "@/modules/settings/components/UploadRulesScreen";

export default async function Page() {
  await requireSetting("access.manage_settings", "/settings/uploads");
  return <UploadRulesScreen />;
}
