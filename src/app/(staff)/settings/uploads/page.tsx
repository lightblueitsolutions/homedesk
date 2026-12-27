import { requireScreen } from "@/modules/settings/server/frame";
import { moduleOn } from "@/core/auth/company-plan";
import { UploadRulesScreen } from "@/modules/settings/components/UploadRulesScreen";

export default async function Page() {
  await requireScreen("order_uploads", "/settings/uploads");
  return <UploadRulesScreen recurring={await moduleOn("recurring_orders")} />;
}
