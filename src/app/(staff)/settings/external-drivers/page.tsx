import { requireScreen } from "@/modules/settings/server/frame";
import { getRegionalSettings } from "@/core/regional/server";
import { ExternalDriversScreen } from "@/modules/settings/components/screens";

export default async function Page() {
  const me = await requireScreen("external_drivers", "/settings/external-drivers");
  const region = await getRegionalSettings(me.tenantId);
  return <ExternalDriversScreen phoneCode={region?.phoneCountryCode ?? ""} />;
}
