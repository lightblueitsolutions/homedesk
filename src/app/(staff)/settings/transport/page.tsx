import { MayChange } from "@/core/ui/may-change";
import { maySetting } from "@/core/permissions/settings-access";
import { requireScreen } from "@/modules/settings/server/frame";
import { TransportScreen } from "@/modules/settings/components/screens";

export default async function Page() {
  const me = await requireScreen("transport", "/settings/transport");
  return (
    <MayChange ok={maySetting(me, "transport", "manage")}>
      <TransportScreen />
    </MayChange>
  );
}
