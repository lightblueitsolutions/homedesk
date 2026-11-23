import type { Metadata } from "next";
import { t } from "@/core/i18n";
import { requireStaff } from "@/core/auth/access";
import { userClient } from "@/core/auth/supabase";
import { FieldCashScreen } from "@/modules/money/components/FieldCashScreen";
import { loadMoneySettings } from "@/modules/money/server/data";
import type { MyCash } from "@/modules/money/model";
import { confirmHandover, loadMyCash } from "@/app/(staff)/money/actions";
import "@/modules/money/components/money.css";

export const metadata: Metadata = {
  title: `${t("money.field.title")} · ${t("shell.product.name")}`,
};

/** Field staff: cash in hand and handing it over at the desk, phone first. */
export default async function FieldCashPage() {
  const me = await requireStaff();
  const db = await userClient();
  const [settings, mine] = await Promise.all([
    loadMoneySettings(db, me.tenantId),
    db.rpc("money_my_cash"),
  ]);
  const cash = (mine.data as MyCash | null) ?? {
    cash_in_hand: 0,
    overdue: 0,
    oldest_collected_at: null,
    overdue_after_hours: 12,
    held: [],
    waiting: null,
    recent: [],
    server_time: new Date().toISOString(),
  };
  return (
    <FieldCashScreen
      initial={cash}
      currency={settings.currency}
      timeZone={settings.timeZone}
      actions={{ refresh: loadMyCash, confirm: confirmHandover }}
    />
  );
}
