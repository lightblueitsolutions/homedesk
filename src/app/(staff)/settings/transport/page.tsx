import { requireScreen } from "@/modules/settings/server/frame";
import { TransportScreen } from "@/modules/settings/components/screens";

export default async function Page() {
  await requireScreen("transport", "/settings/transport");
  return <TransportScreen />;
}
