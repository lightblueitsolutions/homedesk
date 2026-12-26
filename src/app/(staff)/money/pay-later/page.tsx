import type { Metadata } from "next";
import { notFound } from "next/navigation";
import { t } from "@/core/i18n";
import { requireStaff } from "@/core/auth/access";
import { userClient } from "@/core/auth/supabase";
import { PayLaterListScreen } from "@/modules/money/components/PayLater";
import { loadMoneySettings } from "@/modules/money/server/data";
import type { PayLaterList } from "@/modules/money/model";
import {
  loadPayLaterCustomer,
  loadPayLaterList,
  openPayLaterReminder,
  recordSettlement,
} from "../actions";

export const metadata: Metadata = {
  title: `${t("money.payLater.listTitle")} · ${t("shell.product.name")}`,
};

/** The Pay-later list (Phase 2 section 7.3). The database decides who may see balances. */
export default async function PayLaterListPage() {
  const me = await requireStaff();
  const db = await userClient();
  const [settings, list, ownerSettings] = await Promise.all([
    loadMoneySettings(db, me.tenantId),
    db.rpc("pay_later_list", { p_search: null, p_owing_only: true }),
    db.rpc("pay_later_settings"),
  ]);
  const data = (list.data as PayLaterList | null) ?? null;
  if (!data) notFound();
  return (
    <PayLaterListScreen
      initial={data}
      currency={settings.currency}
      serverNow={new Date().toISOString()}
      showSettings={Boolean(ownerSettings.data)}
      load={loadPayLaterList}
      remind={openPayLaterReminder}
      payOff={
        // In full, not for own orders only: the same rule as the customer's page and the database.
        me.isOwner || me.permissions["money.record_payment"] === "full"
          ? { open: loadPayLaterCustomer, settle: recordSettlement }
          : undefined
      }
    />
  );
}
