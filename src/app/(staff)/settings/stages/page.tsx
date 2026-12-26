import { requireScreen } from "@/modules/settings/server/frame";
import { StagesScreen } from "@/modules/settings/components/StagesScreen";

export default async function Page() {
  await requireScreen("stages", "/settings/stages");
  return <StagesScreen />;
}
