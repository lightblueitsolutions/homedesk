import { requireStaff } from "@/core/auth/access";
import { TransportScreen } from "@/modules/settings/components/screens";

export default async function Page() {
  await requireStaff("access.manage_settings");
  return <TransportScreen />;
}
