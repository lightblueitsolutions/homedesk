import { requireSetting } from "@/modules/settings/server/frame";
import { WorkspacesScreen } from "@/modules/settings/components/WorkspacesScreen";

export default async function Page() {
  await requireSetting("access.manage_settings", "/settings/workspaces");
  return <WorkspacesScreen />;
}
