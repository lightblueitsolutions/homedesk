import { MayChange } from "@/core/ui/may-change";
import { maySetting } from "@/core/permissions/settings-access";
import { requireScreen } from "@/modules/settings/server/frame";
import { QuickEntryScreen } from "@/modules/settings/components/screens";

export default async function Page() {
  const me = await requireScreen("quick_entry", "/settings/quick-entry");
  return (
    <MayChange ok={maySetting(me, "quick_entry", "manage")}>
      <QuickEntryScreen />
    </MayChange>
  );
}
