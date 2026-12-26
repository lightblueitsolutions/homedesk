import { MayChange } from "@/core/ui/may-change";
import { maySetting } from "@/core/permissions/settings-access";
import { requireScreen } from "@/modules/settings/server/frame";
import { moduleOn } from "@/core/auth/company-plan";
import { UploadRulesScreen } from "@/modules/settings/components/UploadRulesScreen";

export default async function Page() {
  const me = await requireScreen("order_uploads", "/settings/uploads");
  return (
    <MayChange ok={maySetting(me, "order_uploads", "manage")}>
      <UploadRulesScreen recurring={await moduleOn("recurring_orders")} />
    </MayChange>
  );
}
