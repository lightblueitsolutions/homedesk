import { requireSetting } from "@/modules/settings/server/frame";
import { StagesScreen } from "@/modules/settings/components/StagesScreen";

export default async function Page() {
  await requireSetting("access.manage_settings", "/settings/stages");
  return <StagesScreen />;
}
