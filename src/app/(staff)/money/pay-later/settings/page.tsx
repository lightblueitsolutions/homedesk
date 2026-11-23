import type { Metadata } from "next";
import { notFound } from "next/navigation";
import { t } from "@/core/i18n";
import { requireStaff } from "@/core/auth/access";
import { userClient } from "@/core/auth/supabase";
import { PayLaterSettingsScreen } from "@/modules/money/components/PayLater";
import { loadMoneySettings } from "@/modules/money/server/data";
import type { PayLaterSettings } from "@/modules/money/model";
import { savePayLaterSettings } from "../../actions";

export const metadata: Metadata = {
  title: `${t("money.payLater.settingsTitle")} · ${t("shell.product.name")}`,
};

/** Pay Later settings (Phase 2 section 7.1): the Owner only; the database returns nothing to others. */
export default async function PayLaterSettingsPage() {
  const me = await requireStaff();
  const db = await userClient();
  const [settings, s] = await Promise.all([
    loadMoneySettings(db, me.tenantId),
    db.rpc("pay_later_settings"),
  ]);
  const data = (s.data as PayLaterSettings | null) ?? null;
  if (!data) notFound();
  return (
    <PayLaterSettingsScreen
      initial={data}
      currency={settings.currency}
      save={savePayLaterSettings}
    />
  );
}
