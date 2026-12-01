import type { Metadata } from "next";
import { t } from "@/core/i18n";
import { requireStaff } from "@/core/auth/access";
import { userClient } from "@/core/auth/supabase";
import { loadOffersSettings } from "@/modules/delivery-offers/server/data";
import { saveOffersSettings } from "@/modules/delivery-offers/server/actions";
import { OffersSettingsScreen } from "@/modules/delivery-offers/ui/OffersSettingsScreen";

export const dynamic = "force-dynamic";

export const metadata: Metadata = {
  title: `${t("deliveryOffers.settings.title")} · ${t("shell.product.name")}`,
};

/** Urgent surcharge, promised time and late-delivery compensation per workspace (Phase 3 8.2, 8.3). */
export default async function DeliveryOffersSettingsPage() {
  await requireStaff("loyalty.manage_settings");
  const settings = await loadOffersSettings(await userClient());
  return <OffersSettingsScreen settings={settings} save={saveOffersSettings} />;
}
