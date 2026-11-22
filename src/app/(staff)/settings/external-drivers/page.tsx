import { requireStaff } from "@/core/auth/access";
import { ExternalDriversScreen } from "@/modules/settings/components/screens";

export default async function Page() {
  await requireStaff("field.manage_vehicles");
  return <ExternalDriversScreen />;
}
