import { requireStaff } from "@/core/auth/access";
import { QuickEntryScreen } from "@/modules/settings/components/screens";

export default async function Page() {
  await requireStaff("access.manage_settings");
  return <QuickEntryScreen />;
}
