import { MayChange } from "@/core/ui/may-change";
import { maySetting } from "@/core/permissions/settings-access";
import { requireScreen } from "@/modules/settings/server/frame";
import { VehiclesScreen } from "@/modules/settings/components/screens";

export default async function Page() {
  const me = await requireScreen("vehicles", "/settings/vehicles");
  return (
    <MayChange ok={maySetting(me, "vehicles", "manage")}>
      <VehiclesScreen />
    </MayChange>
  );
}
