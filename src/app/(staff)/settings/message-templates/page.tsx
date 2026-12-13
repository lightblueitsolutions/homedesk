import { requireScreen } from "@/modules/settings/server/frame";
import { TemplatesScreen } from "@/modules/settings/components/screens";

export default async function Page() {
  await requireScreen("templates", "/settings/message-templates");
  return <TemplatesScreen />;
}
