import { requireStaff } from "@/core/auth/access";
import { TemplatesScreen } from "@/modules/settings/components/screens";

export default async function Page() {
  await requireStaff("access.manage_settings");
  return <TemplatesScreen />;
}
