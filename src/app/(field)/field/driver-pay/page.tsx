import type { Metadata } from "next";
import { t } from "@/core/i18n";
import { requireStaff } from "@/core/auth/access";
import { userClient } from "@/core/auth/supabase";
import { readAnswer } from "@/core/auth/link-read";
import { MyDriverPayScreen } from "@/modules/driver-pay/components/MyDriverPayScreen";
import type { Mine } from "@/modules/driver-pay/model";
import { loadMoneySettings } from "@/modules/money/server/data";
import "@/modules/earnings/components/earnings.css";
import "@/modules/driver-pay/components/driver-pay.css";

export const metadata: Metadata = {
  title: `${t("driverPay.mine.title")} · ${t("shell.product.name")}`,
};

/** A staff driver's own pay on the phone (DL-774). */
export default async function FieldDriverPayPage() {
  const me = await requireStaff();
  const db = await userClient();
  const [settings, mine] = await Promise.all([
    loadMoneySettings(db, me.tenantId),
    db.rpc("driver_pay_mine"),
  ]);
  return (
    <MyDriverPayScreen
      mine={readAnswer<Mine>("driver_pay_mine", mine)}
      currency={settings.currency}
    />
  );
}
