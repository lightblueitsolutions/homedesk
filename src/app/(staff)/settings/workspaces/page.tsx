import { requireScreen } from "@/modules/settings/server/frame";
import { WorkspacesScreen } from "@/modules/settings/components/WorkspacesScreen";

export default async function Page() {
  await requireScreen("workspaces", "/settings/workspaces");
  return <WorkspacesScreen />;
}
