import type { Metadata } from "next";
import { t } from "@/core/i18n";
import { requireStaff } from "@/core/auth/access";
import { userClient } from "@/core/auth/supabase";
import { ProfilesScreen } from "@/modules/driver-pay/components/ProfilesScreen";
import type { ProfilesData } from "@/modules/driver-pay/model";
import { loadMoneySettings } from "@/modules/money/server/data";
import "@/modules/driver-pay/components/driver-pay.css";
import { assignDriver, previewProfile, saveProfile, setProfileActive } from "../driver-pay-actions";

export const metadata: Metadata = {
  title: `${t("driverPay.profiles.title")} · ${t("shell.product.name")}`,
};

/** Payment profiles: the Owner edits them; the Owner and branch managers give drivers a profile. */
export default async function PaymentProfilesPage() {
  const me = await requireStaff();
  const db = await userClient();
  const [settings, profiles] = await Promise.all([
    loadMoneySettings(db, me.tenantId),
    db.rpc("driver_pay_profiles"),
  ]);
  return (
    <ProfilesScreen
      data={(profiles.data as ProfilesData | null) ?? null}
      currency={settings.currency}
      actions={{
        save: saveProfile,
        preview: previewProfile,
        setActive: setProfileActive,
        assign: assignDriver,
      }}
    />
  );
}
