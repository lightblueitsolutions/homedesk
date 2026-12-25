import { requireScreen } from "@/modules/settings/server/frame";
import { VehiclesScreen } from "@/modules/settings/components/screens";

export default async function Page() {
  await requireScreen("vehicles", "/settings/vehicles");
  return <VehiclesScreen />;
}
