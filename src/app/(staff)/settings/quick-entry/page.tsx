import { requireSetting } from "@/modules/settings/server/frame";
import { QuickEntryScreen } from "@/modules/settings/components/screens";

export default async function Page() {
  await requireSetting("access.manage_settings", "/settings/quick-entry");
  return <QuickEntryScreen />;
}
