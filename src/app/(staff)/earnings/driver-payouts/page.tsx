import type { Metadata } from "next";
import { t } from "@/core/i18n";
import { requireStaff } from "@/core/auth/access";
import { userClient } from "@/core/auth/supabase";
import { PayoutsScreen } from "@/modules/driver-pay/components/PayoutsScreen";
import type { PayoutsPage } from "@/modules/driver-pay/model";
import { loadMoneySettings } from "@/modules/money/server/data";
import "@/modules/driver-pay/components/driver-pay.css";
import {
  approvePayouts,
  correctPayout,
  loadPayouts,
  overridePayout,
  settlePayouts,
} from "../driver-pay-actions";

export const metadata: Metadata = {
  title: `${t("driverPay.payouts.title")} · ${t("shell.product.name")}`,
};

/** Driver payouts: the Owner, branch managers and cashiers approve and settle; the desk sees external drivers. */
export default async function DriverPayoutsPage() {
  const me = await requireStaff();
  const db = await userClient();
  const [settings, page] = await Promise.all([
    loadMoneySettings(db, me.tenantId),
    db.rpc("driver_pay_payouts", { p_status: null, p_branch_id: null, p_from: null, p_to: null }),
  ]);
  return (
    <PayoutsScreen
      initial={(page.data as PayoutsPage | null) ?? null}
      initialFilters={{ status: null, branchId: null, from: null, to: null }}
      currency={settings.currency}
      actions={{
        load: loadPayouts,
        approve: approvePayouts,
        settle: settlePayouts,
        override: overridePayout,
        correct: correctPayout,
      }}
    />
  );
}
