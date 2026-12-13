import { requireSetting } from "@/modules/settings/server/frame";
import { TransportScreen } from "@/modules/settings/components/screens";

export default async function Page() {
  await requireSetting("access.manage_settings", "/settings/transport");
  return <TransportScreen />;
}
