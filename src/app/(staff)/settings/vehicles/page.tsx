import { requireSetting } from "@/modules/settings/server/frame";
import { VehiclesScreen } from "@/modules/settings/components/screens";

export default async function Page() {
  await requireSetting("field.manage_vehicles", "/settings/vehicles");
  return <VehiclesScreen />;
}
