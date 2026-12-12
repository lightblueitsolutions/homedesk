import { requireSetting } from "@/modules/settings/server/frame";
import { TemplatesScreen } from "@/modules/settings/components/screens";

export default async function Page() {
  await requireSetting("access.manage_settings", "/settings/message-templates");
  return <TemplatesScreen />;
}
