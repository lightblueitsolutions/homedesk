import { requireScreen } from "@/modules/settings/server/frame";
import { UploadRulesScreen } from "@/modules/settings/components/UploadRulesScreen";

export default async function Page() {
  await requireScreen("order_uploads", "/settings/uploads");
  return <UploadRulesScreen />;
}
