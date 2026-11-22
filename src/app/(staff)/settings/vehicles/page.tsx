import { requireStaff } from "@/core/auth/access";
import { VehiclesScreen } from "@/modules/settings/components/screens";

export default async function Page() {
  await requireStaff("field.manage_vehicles");
  return <VehiclesScreen />;
}
