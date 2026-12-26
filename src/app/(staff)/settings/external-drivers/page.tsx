import { MayChange } from "@/core/ui/may-change";
import { maySetting } from "@/core/permissions/settings-access";
import { requireScreen } from "@/modules/settings/server/frame";
import { getRegionalSettings } from "@/core/regional/server";
import { ExternalDriversScreen } from "@/modules/settings/components/screens";

export default async function Page() {
  const me = await requireScreen("external_drivers", "/settings/external-drivers");
  const region = await getRegionalSettings(me.tenantId);
  return (
    <MayChange ok={maySetting(me, "external_drivers", "manage")}>
      <ExternalDriversScreen phoneCode={region?.phoneCountryCode ?? ""} />
    </MayChange>
  );
}
