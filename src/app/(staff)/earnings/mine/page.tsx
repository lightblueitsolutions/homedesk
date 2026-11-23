import type { Metadata } from "next";
import { t } from "@/core/i18n";
import { requireStaff } from "@/core/auth/access";
import { userClient } from "@/core/auth/supabase";
import { MyEarningsScreen } from "@/modules/earnings/components/MyEarningsScreen";
import { monthOf, type Mine } from "@/modules/earnings/model";
import { loadMoneySettings, todayIn } from "@/modules/money/server/data";
import { loadMine } from "../actions";

export const metadata: Metadata = {
  title: `${t("earnings.mine.title")} · ${t("shell.product.name")}`,
};

/** My earnings: every staff member's own incentives (the same screen as on the field phone). */
export default async function MyEarningsPage() {
  const me = await requireStaff();
  const db = await userClient();
  const settings = await loadMoneySettings(db, me.tenantId);
  const month = monthOf(todayIn(settings.timeZone));
  const { data } = await db.rpc("earnings_mine", { p_month: month });
  return (
    <MyEarningsScreen
      initial={(data as Mine | null) ?? null}
      month={month}
      currency={settings.currency}
      load={loadMine}
    />
  );
}
