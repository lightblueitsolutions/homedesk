import { MayChange } from "@/core/ui/may-change";
import { maySetting } from "@/core/permissions/settings-access";
import { requireScreen } from "@/modules/settings/server/frame";
import { StagesScreen } from "@/modules/settings/components/StagesScreen";

export default async function Page() {
  const me = await requireScreen("stages", "/settings/stages");
  return (
    <MayChange ok={maySetting(me, "stages", "manage")}>
      <StagesScreen />
    </MayChange>
  );
}
