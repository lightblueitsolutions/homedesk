import { MayChange } from "@/core/ui/may-change";
import { maySetting } from "@/core/permissions/settings-access";
import { requireScreen } from "@/modules/settings/server/frame";
import { CustomFieldsScreen } from "@/modules/settings/components/screens";

export default async function Page() {
  const me = await requireScreen("custom_fields", "/settings/custom-fields");
  return (
    <MayChange ok={maySetting(me, "custom_fields", "manage")}>
      <CustomFieldsScreen />
    </MayChange>
  );
}
