import { requireStaff } from "@/core/auth/access";
import { WorkspacesScreen } from "@/modules/settings/components/WorkspacesScreen";

export default async function Page() {
  await requireStaff("access.manage_settings");
  return <WorkspacesScreen />;
}
