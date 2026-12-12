import { requireScreen } from "@/modules/settings/server/frame";
import { QuickEntryScreen } from "@/modules/settings/components/screens";

export default async function Page() {
  await requireScreen("quick_entry", "/settings/quick-entry");
  return <QuickEntryScreen />;
}
